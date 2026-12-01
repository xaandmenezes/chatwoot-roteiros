require 'rails_helper'

RSpec.describe Stickers::Deliver do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:chat_id) { '5511999999999@s.whatsapp.net' }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => chat_id }) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:bridge) { create(:user, account: account) }
  let(:sticker) { create(:sticker, :animated_webp, account: account, title: 'Oi') }
  let(:attempt_key) { 'attempt-1' }

  around do |example|
    with_modified_env(
      RYZE_INSTANCE_NAME: 'test-instance',
      RYZE_WEBHOOK_SECRET: 'test-secret',
      RYZE_EDIT_API_TOKEN: 'test-token',
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_PILOT_CHAT_JID: chat_id,
      RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
      RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
    ) { example.run }
  end

  def build_service(overrides = {})
    params = {
      attempt_key: overrides.fetch(:attempt_key, attempt_key),
      file_version: overrides.fetch(:file_version, sticker.file_version),
      in_reply_to: overrides.fetch(:in_reply_to, nil)
    }
    described_class.new(
      sticker: overrides.fetch(:sticker, sticker),
      conversation: overrides.fetch(:conversation, conversation),
      user: overrides.fetch(:user, agent),
      params: params
    )
  end

  it 'validates attempt_key before opening the sticker file from storage' do
    expect(sticker.file.blob).not_to receive(:open)

    expect { build_service(attempt_key: '').perform }.to raise_error(ActiveRecord::RecordInvalid)
    expect { build_service(attempt_key: 'a' * (StickerDelivery::MAX_ATTEMPT_KEY_LENGTH + 1)).perform }.to raise_error(ActiveRecord::RecordInvalid)
  end

  it 'creates a sticker message, independent attachment copy, and delivery record' do
    delivery = build_service.perform
    message = delivery.message
    attachment = message.attachments.sole

    expect(message).to be_outgoing
    expect(message).to be_sticker
    expect(message.content).to be_nil
    expect(message.private?).to be(false)
    expect(attachment.file_type).to eq('image')
    expect(attachment.meta).to eq({ 'is_sticker' => true, 'animated' => true })
    expect(attachment.file.blob.id).not_to eq(sticker.file.blob.id)
  end

  it 'prepares Ryze sticker delivery metadata with effective pack settings and optional reply target' do
    account.update!(sticker_pack_name: 'Conta Pack', sticker_pack_publisher: 'Conta Pub')
    reply_target = create(:message, account: account, inbox: inbox, conversation: conversation,
                                    message_type: :incoming, source_id: '3EB0TARGET1')

    delivery = build_service(in_reply_to: reply_target.id).perform
    message = delivery.message

    expect(delivery.in_reply_to_id).to eq(reply_target.id)
    expect(message.content_attributes['in_reply_to']).to eq(reply_target.id)
    expect(message.content_attributes['in_reply_to_external_id']).to eq('3EB0TARGET1')
    expect(message.additional_attributes[Ryze::OutboundDelivery::DELIVERY_KEY]).to include(
      'state' => 'queued',
      'kind' => 'sticker',
      'pack_name' => 'Conta Pack',
      'pack_publisher' => 'Conta Pub'
    )
  end

  it 'raises UnsupportedConversation when conversation is not a Ryze pilot and Error on cross-account sticker' do
    other_conversation = create(:conversation, account: account)
    expect { build_service(conversation: other_conversation).perform }.to raise_error(Stickers::Deliver::UnsupportedConversation)

    other_sticker = create(:sticker, account: create(:account))
    expect { build_service(sticker: other_sticker).perform }.to raise_error(Stickers::Deliver::Error)
  end

  it 'raises InvalidReplyTarget for private, deleted, missing, or cross-conversation reply targets' do
    private_note = create(:message, account: account, inbox: inbox, conversation: conversation, private: true)
    deleted_msg = create(:message, account: account, inbox: inbox, conversation: conversation, content_attributes: { deleted: true })
    foreign_msg = create(:message, account: account, inbox: inbox, conversation: create(:conversation, account: account, inbox: inbox))

    [private_note.id, deleted_msg.id, foreign_msg.id, 0, 'invalid'].each do |target_id|
      expect { build_service(in_reply_to: target_id).perform }.to raise_error(Stickers::Deliver::InvalidReplyTarget)
    end
  end

  it 'raises StickerChanged and cleans up the tempfile when ActiveStorage::FileNotFoundError occurs' do
    tempfile = Tempfile.new(['sticker-test', '.webp'])
    tempfile_path = tempfile.path
    allow(Tempfile).to receive(:new).and_call_original
    allow(Tempfile).to receive(:new).with(['sticker', '.webp']).and_return(tempfile)
    allow(sticker.file.blob).to receive(:open).and_raise(ActiveStorage::FileNotFoundError)

    expect { build_service.perform }.to raise_error(Stickers::Deliver::StickerChanged)
    expect(tempfile.closed?).to be(true)
    expect(File.exist?(tempfile_path)).to be(false)
    expect(StickerDelivery.count).to eq(0)
  end

  it 'rechecks archived status and file_version inside the transaction' do
    archived_service = build_service
    allow(archived_service).to receive(:sticker_upload).and_wrap_original do |original|
      upload = original.call
      Sticker.find(sticker.id).update!(archived_at: Time.current)
      upload
    end

    expect { archived_service.perform }.to raise_error(Stickers::Deliver::StickerArchived)
    expect(StickerDelivery.count).to eq(0)

    sticker.reload.update!(archived_at: nil)
    changed_service = build_service
    allow(changed_service).to receive(:sticker_upload).and_wrap_original do |original|
      upload = original.call
      other = create(:sticker, account: account)
      Sticker.find(sticker.id).file.attach(other.file.blob)
      upload
    end

    expect { changed_service.perform }.to raise_error(Stickers::Deliver::StickerChanged)
    expect(conversation.messages.count).to eq(0)
  end

  it 'handles concurrent RecordNotUnique and RecordInvalid races idempotently' do
    winner = StickerDelivery.create!(
      account: account,
      sticker: sticker,
      conversation: conversation,
      user: agent,
      attempt_key: attempt_key,
      file_version: sticker.file_version
    )

    service = build_service
    allow(service).to receive(:existing_delivery).and_return(nil, winner)
    allow(service).to receive(:validate_delivery_attributes!)
    allow(service).to receive(:create_delivery).and_raise(ActiveRecord::RecordNotUnique.new('duplicate key'))

    expect(service.perform).to eq(winner)

    other_sticker = create(:sticker, account: account)
    mismatch_service = build_service(sticker: other_sticker, file_version: other_sticker.file_version)
    allow(mismatch_service).to receive(:existing_delivery).and_return(nil, winner)
    allow(mismatch_service).to receive(:validate_delivery_attributes!)
    allow(mismatch_service).to receive(:create_delivery).and_raise(ActiveRecord::RecordInvalid.new(StickerDelivery.new))

    expect { mismatch_service.perform }.to raise_error(Stickers::Deliver::AttemptMismatch)
  end

  it 'rolls back StickerDelivery and cleans up the tempfile when message saving fails' do
    tempfile = Tempfile.new(['sticker-test', '.webp'])
    tempfile_path = tempfile.path
    allow(Tempfile).to receive(:new).and_call_original
    allow(Tempfile).to receive(:new).with(['sticker', '.webp']).and_return(tempfile)
    allow(conversation.messages).to receive(:build).and_wrap_original do |method, *args|
      msg = method.call(*args)
      allow(msg).to receive(:save!).and_raise(StandardError, 'delivery failed')
      msg
    end

    expect { build_service.perform }.to raise_error(StandardError, 'delivery failed')
    expect(StickerDelivery.count).to eq(0)
    expect(conversation.messages.count).to eq(0)
    expect(tempfile.closed?).to be(true)
    expect(File.exist?(tempfile_path)).to be(false)
  end
end
