require 'rails_helper'

RSpec.describe Ryze::HistoricalSync::MediaAttacher do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:chat_jid) { '5511999999999@s.whatsapp.net' }
  let(:conversation) do
    create(:conversation, account: account, inbox: inbox, contact: contact, additional_attributes: { 'whatsapp_jid' => chat_jid }).reload
  end
  let(:client) { instance_double(Ryze::Client) }
  let(:attacher) do
    described_class.new(
      conversation: conversation,
      client: client,
      deadline: 20.seconds.from_now,
      locked_write: ->(&block) { conversation.with_lock(&block) }
    )
  end
  let(:webp_bytes) { "RIFF\x18\x00\x00\x00WEBPVP8L\x0c\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00".b }
  let(:sticker_item) { { 'id' => 'STK-HIST-1', 'type' => 'sticker', 'timestamp' => 1.hour.ago.iso8601, 'mediaSize' => webp_bytes.bytesize } }

  def ok_response(body)
    instance_double(Net::HTTPSuccess, code: '200', body: body.to_json)
  end

  def not_found_response
    instance_double(Net::HTTPResponse, code: '404', body: { success: false }.to_json)
  end

  it 'defaults sticker MIME and extension to image/webp and .webp when omitted by Ryze' do
    allow(client).to receive(:get).with('chat/base64', messageId: 'STK-HIST-1').and_return(
      ok_response(success: true, base64: Base64.strict_encode64(webp_bytes))
    )

    message = conversation.messages.build(
      account: account,
      inbox: inbox,
      historical_import: true,
      message_type: :incoming,
      sender: contact,
      source_id: 'STK-HIST-1',
      additional_attributes: { 'ryze_historical_sync' => true }
    )

    attacher.with_download(sticker_item, 'STK-HIST-1', 'sticker') do |blob|
      attacher.assign(message, sticker_item, 'sticker', blob)
      message.save!
    end

    expect(message.reload.content_type).to eq('sticker')
    expect(message.content).to be_nil
    attachment = message.attachments.sole
    expect(attachment.file_type).to eq('image')
    expect(attachment.file.content_type).to eq('image/webp')
    expect(attachment.file.filename.to_s).to end_with('.webp')
    expect(attachment.file.download).to eq(webp_bytes)
  end

  it 'stores a repairable sticker placeholder when download fails and sets content_type to sticker on repair' do
    allow(client).to receive(:get).with('chat/base64', messageId: 'STK-HIST-1').and_return(
      not_found_response,
      ok_response(success: true, base64: Base64.strict_encode64(webp_bytes))
    )

    message = conversation.messages.build(
      account: account,
      inbox: inbox,
      historical_import: true,
      message_type: :incoming,
      sender: contact,
      source_id: 'STK-HIST-1',
      additional_attributes: { 'ryze_historical_sync' => true }
    )

    attacher.with_download(sticker_item, 'STK-HIST-1', 'sticker') do |blob|
      attacher.assign(message, sticker_item, 'sticker', blob)
      message.save!
    end

    expect(message.reload.content_type).to eq('sticker')
    expect(message.attachments).to be_empty
    expect(message.additional_attributes).to have_key(described_class::PENDING_KEY)

    attacher.repair_pending

    expect(message.reload.content_type).to eq('sticker')
    expect(message.content).to be_nil
    expect(message.additional_attributes).not_to have_key(described_class::PENDING_KEY)
    expect(message.attachments.sole.file.download).to eq(webp_bytes)
  end

  it 'allows live incoming attachment replay to repair a historical sticker placeholder without duplicating' do
    allow(client).to receive(:get).with('chat/base64', messageId: 'STK-HIST-1').and_return(not_found_response)

    placeholder = conversation.messages.build(
      account: account,
      inbox: inbox,
      historical_import: true,
      message_type: :incoming,
      sender: contact,
      source_id: 'STK-HIST-1',
      additional_attributes: { 'ryze_historical_sync' => true }
    )

    attacher.with_download(sticker_item, 'STK-HIST-1', 'sticker') do |blob|
      attacher.assign(placeholder, sticker_item, 'sticker', blob)
      placeholder.save!
    end

    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(webp_bytes), filename: 'sticker.webp', content_type: 'image/webp')
    params = ActionController::Parameters.new(
      message_type: 'incoming',
      content_type: 'sticker',
      source_id: 'STK-HIST-1',
      attachments: [blob.signed_id]
    )

    repaired = Messages::MessageBuilder.new(nil, conversation, params).perform(replay_incoming_attachments: true)

    expect(repaired.id).to eq(placeholder.id)
    expect(repaired.reload.content_type).to eq('sticker')
    expect(repaired.content).to be_nil
    expect(repaired.attachments.sole.file.download).to eq(webp_bytes)
    expect(conversation.messages.where(source_id: 'STK-HIST-1').count).to eq(1)
  end

  it 'dispatches a single message update on audio repair and none on failed retry rotation' do
    audio_bytes = Rails.root.join('spec/assets/sample.ogg').binread
    audio_item = {
      'id' => 'AUD-HIST-1',
      'type' => 'audio',
      'timestamp' => 1.hour.ago.iso8601,
      'mediaSize' => audio_bytes.bytesize,
      'mimeType' => 'audio/ogg'
    }
    allow(client).to receive(:get).with('chat/base64', messageId: 'AUD-HIST-1').and_return(
      not_found_response,
      not_found_response,
      ok_response(success: true, base64: Base64.strict_encode64(audio_bytes))
    )

    placeholder = conversation.messages.build(
      account: account,
      inbox: inbox,
      historical_import: true,
      message_type: :incoming,
      sender: contact,
      source_id: 'AUD-HIST-1',
      created_at: 1.hour.ago,
      updated_at: 1.hour.ago,
      additional_attributes: { 'ryze_historical_sync' => true }
    )
    attacher.with_download(audio_item, 'AUD-HIST-1', 'audio') do |blob|
      attacher.assign(placeholder, audio_item, 'audio', blob)
      placeholder.save!
    end

    allow(Rails.configuration.dispatcher).to receive(:dispatch)

    # Failed retry rotation updates only updated_at and must not dispatch MESSAGE_UPDATED.
    attacher.repair_message(placeholder.reload, rotate: true)
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch).with(Events::Types::MESSAGE_UPDATED, any_args)

    # Successful audio repair dispatches MESSAGE_UPDATED once (no duplicate from Enterprise audio callback).
    attacher.repair_message(placeholder.reload)
    expect(Rails.configuration.dispatcher).to have_received(:dispatch)
      .with(Events::Types::MESSAGE_UPDATED, any_args)
      .once
    expect(placeholder.reload.attachments.sole.file_type).to eq('audio')
  end
end
