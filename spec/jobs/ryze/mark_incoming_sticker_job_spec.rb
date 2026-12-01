require 'rails_helper'

RSpec.describe Ryze::MarkIncomingStickerJob do
  let(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.inbox }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:source_id) { 'WA-IN-STK-1' }
  let(:conversation) do
    create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => jid })
  end

  def create_incoming_image(content: nil, deleted: nil, file_type: :image, conv: conversation, sid: source_id)
    message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conv,
      message_type: :incoming,
      content: content,
      content_type: :text,
      source_id: sid,
      content_attributes: deleted ? { deleted: true } : {}
    )
    attachment = message.attachments.new(account: account, file_type: file_type)
    attachment.file.attach(io: StringIO.new('webp-bytes'), filename: 'sticker.webp', content_type: 'image/webp')
    attachment.save!
    message
  end

  it 'marks an incoming image message as a sticker with animated metadata and skips echo to the bridge' do
    create(:webhook, inbox: inbox, account: account, url: channel.webhook_url, subscriptions: ['message_updated'])
    audit = create(:webhook, account: account, subscriptions: ['message_updated'])
    message = create_incoming_image

    expect do
      perform_enqueued_jobs(only: EventDispatcherJob) do
        described_class.perform_now(inbox.id, [jid], source_id, true)
      end
    end.to have_enqueued_job(WebhookJob).with(
      audit.url, hash_including(event: 'message_updated', content_type: 'sticker'), :account_webhook,
      secret: audit.secret, delivery_id: instance_of(String)
    )

    expect(WebhookJob).not_to have_been_enqueued.with(channel.webhook_url, any_args)
    expect(message.reload.content_type).to eq('sticker')
    expect(message.additional_attributes).to include('ryze_sticker' => { 'animated' => true })
  end

  it 'is idempotent when run repeatedly with animated false' do
    message = create_incoming_image

    2.times { described_class.perform_now(inbox.id, [jid], source_id, false) }

    expect(message.reload.content_type).to eq('sticker')
    expect(message.additional_attributes).to include('ryze_sticker' => { 'animated' => false })
  end

  it 'raises RetryableLookupError and schedules retry when the incoming message has not arrived yet' do
    expect do
      described_class.new.perform(inbox.id, [jid], 'MISSING-STICKER-ID', false)
    end.to raise_error(described_class::RetryableLookupError)

    expect do
      described_class.perform_now(inbox.id, [jid], 'MISSING-STICKER-ID', false)
    end.to have_enqueued_job(described_class).with(inbox.id, [jid], 'MISSING-STICKER-ID', false)
  end

  it 'skips deleted messages, captioned messages, multi-attachment messages, non-images, and group conversations' do
    deleted_msg = create_incoming_image(deleted: true, sid: 'SID-DEL')
    captioned_msg = create_incoming_image(content: 'Legenda', sid: 'SID-TXT')
    non_image_msg = create_incoming_image(file_type: :file, sid: 'SID-FILE')

    multi_msg = create_incoming_image(sid: 'SID-MULTI')
    extra = multi_msg.attachments.new(account: account, file_type: :image)
    extra.file.attach(io: StringIO.new('extra'), filename: 'extra.webp', content_type: 'image/webp')
    extra.save!

    group_conv = create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => '120363000001@g.us' })
    group_msg = create_incoming_image(conv: group_conv, sid: 'SID-GRP')

    [
      [[jid], 'SID-DEL'],
      [[jid], 'SID-TXT'],
      [[jid], 'SID-FILE'],
      [[jid], 'SID-MULTI'],
      [['120363000001@g.us'], 'SID-GRP']
    ].each do |chats, sid|
      described_class.perform_now(inbox.id, chats, sid, true)
    end

    [deleted_msg, captioned_msg, non_image_msg, multi_msg, group_msg].each do |msg|
      expect(msg.reload.content_type).to eq('text')
      expect(msg.additional_attributes).not_to have_key('ryze_sticker')
    end
  end
end
