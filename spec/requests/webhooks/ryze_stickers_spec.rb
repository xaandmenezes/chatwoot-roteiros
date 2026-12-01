require 'rails_helper'

RSpec.describe 'Ryze sticker webhooks', type: :request do
  include ActiveJob::TestHelper

  let(:account) { create(:account) }
  let(:channel) { create(:channel_api, account: account) }
  let(:inbox) { channel.reload.inbox }
  let(:bridge) { create(:user, account: account) }
  let(:author) { create(:user, account: account) }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:lid) { '100200300400500@lid' }
  let(:secret) { 'sticker-webhook-secret' }
  let(:instance_name) { 'psr-sticker-instance' }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid }).reload }

  around do |example|
    with_modified_env(
      RYZE_WEBHOOK_SECRET: secret,
      RYZE_INSTANCE_NAME: instance_name,
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_EDIT_API_TOKEN: 'sticker-token',
      RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
      RYZE_PILOT_CHAT_JID: jid,
      RYZE_EDIT_CONVERSATION_ID: conversation.display_id.to_s
    ) { example.run }
  end

  def post_webhook(payload)
    post '/webhooks/ryze', params: payload, as: :json, headers: { 'Authorization' => "Bearer #{secret}" }
  end

  describe 'Ryze::WebhookEvent sticker helpers' do
    it 'detects incoming stickers, animation flag, tracked sticker deliveries, and logs sticker type' do
      incoming_event = Ryze::WebhookEvent.new(ActionController::Parameters.new(
                                                event: 'message.exchange',
                                                data: {
                                                  id: 'IN-STK-1',
                                                  direction: 'incoming',
                                                  chat: { jid: jid, type: 'private' },
                                                  message: { type: 'sticker', sticker: { isAnimated: true } }
                                                }
                                              ))
      outgoing_event = Ryze::WebhookEvent.new(ActionController::Parameters.new(
                                                event: 'message.exchange',
                                                data: {
                                                  id: 'OUT-STK-1',
                                                  direction: 'outgoing',
                                                  chat: { jid: jid, type: 'private' },
                                                  message: { type: 'sticker', source: 'psr-cw-signed-token' }
                                                }
                                              ))

      expect(incoming_event).to be_incoming_sticker
      expect(incoming_event.sticker_animated?).to be(true)
      expect(incoming_event.message_type).to eq('sticker')
      expect(incoming_event.pilot_log_line).to include('type=sticker direction=incoming')
      expect(outgoing_event).to be_tracked_delivery
      expect(outgoing_event).to be_outgoing_change
    end
  end

  describe 'incoming sticker marking and replay deduplication' do
    let(:source_id) { 'WA-IN-STK-99' }
    let(:dedup_key) { "PSR_RYZE_INCOMING_STICKER:#{Digest::SHA256.hexdigest(source_id)}" }
    let(:incoming_payload) do
      {
        event: 'message.exchange',
        instanceData: { instance: instance_name },
        data: {
          id: source_id,
          direction: 'incoming',
          timestamp: '2026-12-01T12:00:00Z',
          chat: { jid: jid, lid: lid, type: 'private' },
          message: { type: 'sticker', sticker: { isAnimated: true } }
        }
      }
    end

    after { Redis::Alfred.delete(dedup_key) }

    it 'enqueues MarkIncomingStickerJob once via Redis dedup, marks the message, and reuses it on attachment replay' do
      blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new('webp-data'), filename: 'stk.webp', content_type: 'image/webp')
      incoming = Messages::MessageBuilder.new(
        nil, conversation,
        ActionController::Parameters.new(message_type: 'incoming', source_id: source_id, attachments: [blob.signed_id])
      ).perform(replay_incoming_attachments: true)

      expect do
        perform_enqueued_jobs(only: Ryze::MarkIncomingStickerJob) do
          post_webhook(incoming_payload)
          post_webhook(incoming_payload)
        end
      end.to change { incoming.reload.content_type }.from('text').to('sticker')

      expect(response).to have_http_status(:ok)
      expect(incoming.additional_attributes).to include('ryze_sticker' => { 'animated' => true })

      replayed = Messages::MessageBuilder.new(
        nil, conversation,
        ActionController::Parameters.new(message_type: 'incoming', source_id: source_id, attachments: [blob.signed_id])
      ).perform(replay_incoming_attachments: true)
      expect(replayed.id).to eq(incoming.id)
      expect(conversation.messages.where(source_id: source_id).count).to eq(1)
    end

    it 'ignores group chats and releases dedup key if job enqueue fails' do
      group_payload = incoming_payload.deep_merge(data: { chat: { jid: '120363000001@g.us', lid: nil, type: 'group' } })
      expect { post_webhook(group_payload) }.not_to have_enqueued_job(Ryze::MarkIncomingStickerJob)
      expect(response).to have_http_status(:ok)

      allow(Ryze::MarkIncomingStickerJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError)
      allow(Rails.logger).to receive(:warn)
      post_webhook(incoming_payload)

      expect(response).to have_http_status(:ok)
      expect(Redis::Alfred.get(dedup_key)).to be_nil
    end
  end

  describe 'outgoing tracked sticker confirmation webhook' do
    it 'confirms an unknown-state sticker delivery and rejects a mismatched messageType' do
      message = conversation.messages.build(
        account: account, inbox: inbox, message_type: :outgoing, content_type: :sticker, private: false, sender: author
      )
      attachment = message.attachments.new(account: account, file_type: :image)
      attachment.file.attach(io: StringIO.new('webp'), filename: 'stk.webp', content_type: 'image/webp')
      Ryze::OutboundDelivery.prepare_sticker(message, pack_name: 'Pack', pack_publisher: 'Pub')
      message.save!
      message.update!(
        status: :failed,
        external_error: 'ryze_delivery_unknown',
        additional_attributes: message.additional_attributes.merge(
          Ryze::OutboundDelivery::DELIVERY_KEY => message.additional_attributes[Ryze::OutboundDelivery::DELIVERY_KEY].merge('state' => 'unknown')
        )
      )

      tracking_source = Ryze::OutboundMessageCorrelation.new(message).tracking_source
      base_payload = {
        event: 'message.exchange',
        instanceData: { instance: instance_name },
        data: {
          id: 'WA-OUT-STK-77',
          direction: 'outgoing',
          chat: { jid: jid, type: 'private' },
          message: { type: 'text', content: '', source: tracking_source }
        }
      }

      post_webhook(base_payload)
      expect(response).to have_http_status(:ok)
      expect(message.reload.source_id).to be_nil

      post_webhook(base_payload.deep_merge(data: { message: { type: 'sticker', content: '', source: tracking_source } }))
      expect(response).to have_http_status(:ok)
      expect(message.reload).to have_attributes(source_id: 'WA-OUT-STK-77', status: 'sent', external_error: nil)
    end
  end
end
