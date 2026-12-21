require 'rails_helper'

RSpec.describe 'Ryze inbound message changes', type: :request do
  let(:secret) { 'ryze-test-secret' }
  let(:instance_name) { 'psr-test-instance' }
  let(:channel) { create(:channel_api) }
  let(:inbox) { channel.reload.inbox }
  let(:account) { inbox.account }
  let(:jid) { '5511999999999@s.whatsapp.net' }
  let(:lid) { '100200300400500@lid' }
  let(:source_id) { 'ryze-message-123' }
  let(:edit_timestamp) { '2026-11-25T18:20:30Z' }
  let(:payload) do
    {
      event: 'message.exchange',
      instanceData: { instance: instance_name },
      data: {
        id: source_id,
        direction: 'incoming',
        timestamp: '2026-11-25T18:20:00Z',
        chat: { jid: jid, lid: lid, type: 'private' },
        message: {
          type: 'message_edit',
          content: 'Texto atualizado',
          isEdit: true,
          edit: {
            timestamp: edit_timestamp,
            attribute: 'message_edit',
            originalTimestamp: '2026-11-25T18:19:00Z',
            originalContent: 'Texto original'
          }
        }
      }
    }
  end

  def post_event(event_payload, token: secret)
    headers = { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{token}" }
    with_modified_env(
      RYZE_WEBHOOK_SECRET: secret,
      RYZE_INSTANCE_NAME: instance_name,
      RYZE_INBOX_ID: inbox.id.to_s
    ) do
      post '/webhooks/ryze', params: event_payload.to_json, headers: headers
    end
  end

  def stub_change_service(perform_result: true)
    service = instance_double(Ryze::IncomingMessageChange, perform: perform_result)
    allow(Ryze::IncomingMessageChange).to receive(:new).and_return(service)
    service
  end

  it 'applies an incoming edit to the original message using both WhatsApp chat identifiers' do
    service = stub_change_service

    post_event(payload)

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).to have_received(:new).with(
      inbox: inbox, event: have_attributes(source_id: source_id, chat_ids: [jid, lid], content: 'Texto atualizado',
                                           edited_at: Time.iso8601(edit_timestamp), customer_revoked?: false)
    )
    expect(service).to have_received(:perform)
  end

  it 'applies an incoming revocation to the original message' do
    service = stub_change_service
    revoked_payload = payload.deep_dup
    revoked_payload.dig(:data, :message).merge!(type: 'message_revoke', content: '', isEdit: false)
    revoked_payload.dig(:data, :message).delete(:edit)
    revoked_payload.dig(:data, :message)[:revoke] = { revokeType: 'sender_revoke', participant: nil }

    post_event(revoked_payload)

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).to have_received(:new).with(
      inbox: inbox, event: have_attributes(source_id: source_id, chat_ids: [jid, lid], content: nil,
                                           edited_at: nil, customer_revoked?: true)
    )
    expect(service).to have_received(:perform)
  end

  it 'updates and then revokes the persisted original message through authenticated requests' do
    conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
    original_message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      message_type: :incoming,
      private: false,
      source_id: source_id,
      content: 'Texto original'
    )

    post_event(payload)

    expect(response).to have_http_status(:ok)
    expect(original_message.reload).to have_attributes(content: 'Texto atualizado', deleted: nil)

    revoked_payload = payload.deep_dup
    revoked_payload.dig(:data, :message).merge!(type: 'message_revoke', content: '', isEdit: false)
    revoked_payload.dig(:data, :message).delete(:edit)
    revoked_payload.dig(:data, :message)[:revoke] = { revokeType: 'sender_revoke', participant: nil }

    post_event(revoked_payload)

    expect(response).to have_http_status(:ok)
    expect(original_message.reload).to have_attributes(
      content: I18n.t('conversations.messages.deleted'),
      deleted: true,
      content_attributes: include('deleted' => true, 'deleted_by_customer' => true)
    )
    expect(original_message.agent_view_data(original_message.push_event_data)).to include(content: 'Texto atualizado')
    expect(original_message.customer_revocation).to have_attributes(content: 'Texto atualizado', edited: true)
    expect(conversation.messages.incoming.count).to eq(1)
  end

  it 'acknowledges unrelated Ryze events without processing them' do
    allow(Ryze::IncomingMessageChange).to receive(:new)

    post_event(payload.merge(event: 'message.status'))

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).not_to have_received(:new)
  end

  it 'acknowledges outgoing edits without processing them' do
    allow(Ryze::IncomingMessageChange).to receive(:new)
    outgoing_payload = payload.deep_dup
    outgoing_payload[:data][:direction] = 'outgoing'

    post_event(outgoing_payload)

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).not_to have_received(:new)
  end

  it 'acknowledges events for a different configured instance without processing them' do
    allow(Ryze::IncomingMessageChange).to receive(:new)
    other_instance_payload = payload.deep_dup
    other_instance_payload[:instanceData][:instance] = 'another-instance'

    post_event(other_instance_payload)

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).not_to have_received(:new)
  end

  it 'acknowledges an event outside the configured pilot chat without processing it' do
    allow(Ryze::IncomingMessageChange).to receive(:new)
    other_chat_payload = payload.deep_dup
    other_chat_payload.dig(:data, :chat)[:jid] = '5511888888888@s.whatsapp.net'

    with_modified_env(
      RYZE_WEBHOOK_SECRET: secret,
      RYZE_INSTANCE_NAME: instance_name,
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_PILOT_CHAT_JID: jid
    ) do
      post '/webhooks/ryze', params: other_chat_payload.to_json,
                             headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{secret}" }
    end

    expect(response).to have_http_status(:ok)
    expect(Ryze::IncomingMessageChange).not_to have_received(:new)
  end

  context 'when a sender revocation carries a different chat identifier during the pilot' do
    let(:revocation) do
      payload.deep_merge(data: { chat: { jid: lid, lid: nil }, message: { type: 'message_revoke', revoke: { revokeType: 'sender_revoke' } } })
    end
    let(:pilot_conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid }) }
    let(:other_conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: 'other@lid' }) }

    around { |example| with_modified_env(RYZE_PILOT_CHAT_JID: jid) { example.run } }

    def incoming_in(conversation)
      create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, source_id: source_id, content: 'Original')
    end

    it 'retains the agent copy and marks only the original once, including on redelivery' do
      original = incoming_in(pilot_conversation)

      expect { 2.times { post_event(revocation) } }.to change(MessageRevocation, :count).by(1)

      expect(response).to have_http_status(:ok)
      expect(original.reload).to be_deleted_by_customer
      expect(original.customer_revocation.content).to eq('Original')
    end

    it 'also resolves an incoming sender revocation with no chat identifiers' do
      original = incoming_in(pilot_conversation)
      revocation[:data].delete(:chat)
      post_event(revocation)

      expect(response).to have_http_status(:ok)
      expect(original.reload).to be_deleted_by_customer
    end

    it 'acknowledges a revocation for a stored message outside the pilot without marking it' do
      other = incoming_in(other_conversation)
      post_event(revocation)

      expect(response).to have_http_status(:ok)
      expect(other.reload.deleted).to be_nil
    end

    it 'requests redelivery if the original is late and succeeds once it arrives' do
      post_event(revocation)
      expect(response).to have_http_status(:service_unavailable)
      expect(response.headers['Retry-After']).to be_present

      original = incoming_in(pilot_conversation)
      post_event(revocation)
      expect(response).to have_http_status(:ok)
      expect(original.reload).to be_deleted_by_customer
    end

    it 'keeps matching either supplied alias when the event explicitly names the pilot' do
      pilot_conversation.update!(additional_attributes: { whatsapp_jid: lid })
      original = incoming_in(pilot_conversation)
      post_event(revocation.deep_merge(data: { chat: { jid: jid, lid: lid } }))

      expect(response).to have_http_status(:ok)
      expect(original.reload).to be_deleted_by_customer
    end

    it 'leaves both conversations untouched on a source ID collision' do
      original = incoming_in(pilot_conversation)
      other = incoming_in(other_conversation)
      post_event(revocation)

      expect(response).to have_http_status(:conflict)
      expect(original.reload.deleted).to be_nil
      expect(other.reload.deleted).to be_nil
    end

    it 'does not apply this fallback to administrator revocations' do
      original = incoming_in(pilot_conversation)
      revocation[:data][:message][:revoke][:revokeType] = 'admin_revoke'
      post_event(revocation)

      expect(response).to have_http_status(:ok)
      expect(original.reload.deleted).to be_nil
    end
  end

  it 'records a safe correlation for an ignored pilot event without logging other chats' do
    logs = []
    allow(Rails.logger).to receive(:info).and_call_original
    allow(Rails.logger).to receive(:info).with(/Ryze pilot/) { |line| logs << line }
    ignored = payload.deep_dup
    ignored[:data][:direction] = 'outgoing'
    ignored[:data][:message][:type] = 'private-provider-value'
    with_modified_env(RYZE_PILOT_CHAT_JID: jid) do
      post_event(ignored, token: 'invalid')
      post_event(ignored.deep_merge(data: { chat: { jid: 'other@lid' } }))
      post_event(ignored)
    end

    expect(logs).to eq(["Ryze pilot type=other direction=outgoing id_hash=#{Digest::SHA256.hexdigest(source_id).first(16)}"])
  end

  it 'returns service unavailable while the integration is not configured' do
    with_modified_env RYZE_WEBHOOK_SECRET: nil, RYZE_INSTANCE_NAME: nil, RYZE_INBOX_ID: nil do
      post '/webhooks/ryze', params: payload.to_json,
                             headers: { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{secret}" }
    end

    expect(response).to have_http_status(:service_unavailable)
  end

  it 'rejects a request with an invalid bearer token' do
    post_event(payload, token: 'invalid-token')

    expect(response).to have_http_status(:unauthorized)
  end

  it 'filters message content and provider credentials from request parameter logs' do
    stub_change_service
    logged_parameters = []
    capture_start_processing = lambda do |_name, _started, _finished, _id, event_payload|
      next unless event_payload[:controller] == 'Webhooks::RyzeController'

      logged_parameters << event_payload[:params]
    end
    payload_with_provider_token = payload.deep_dup
    payload_with_provider_token[:instanceData][:token] = 'provider-instance-token'

    ActiveSupport::Notifications.subscribed(capture_start_processing, 'start_processing.action_controller') do
      post_event(payload_with_provider_token)
    end

    expect(response).to have_http_status(:ok)
    expect(logged_parameters).to be_present
    logged_request = logged_parameters.first.to_json
    expect(logged_request).not_to include('Texto atualizado', 'Texto original', secret, 'provider-instance-token', jid, lid)
  end

  it 'logs safe incoming payload schema when opted in without leaking PII or breaking parameter filtering' do
    schema_logs = []
    logged_parameters = []
    allow(Rails.logger).to receive(:info).and_call_original
    allow(Rails.logger).to receive(:info).with(/\ARyze payload schema /) { |line| schema_logs << line }
    capture_start_processing = lambda do |_name, _started, _finished, _id, event_payload|
      logged_parameters << event_payload[:params] if event_payload[:controller] == 'Webhooks::RyzeController'
    end

    referral_payload = {
      event: 'message.exchange',
      instanceData: { instance: instance_name, token: 'provider-instance-token' },
      data: {
        id: source_id,
        direction: 'incoming',
        chat: { jid: jid, lid: lid, type: 'private' },
        message: {
          type: 'text',
          content: 'Quero saber mais sobre o seguro',
          referral: { sourceUrl: 'https://fb.me/promo', ctwaClid: 'ctwa-123' },
          contextInfo: { externalAdReply: { title: 'Anuncio PSR', mediaType: 1 } },
          items: [{ sku: 'psr-1' }, { hiddenSecondItem: 'skip' }]
        }.merge(jid => { ack: true })
      }
    }

    with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') do
      ActiveSupport::Notifications.subscribed(capture_start_processing, 'start_processing.action_controller') do
        post_event(referral_payload)
      end
    end

    expect(response).to have_http_status(:ok)
    expect(schema_logs.size).to eq(1)
    schema_line = schema_logs.first
    expect(schema_line).to include('direction=incoming chat_type=private message_type=text')
    expect(schema_line).to include('message.referral.sourceUrl', 'message.contextInfo.externalAdReply.title',
                                   'message.items[].sku', 'message.<redacted_key>.ack')
    expect(schema_line).not_to include('Quero saber mais sobre o seguro', 'https://fb.me/promo', 'ctwa-123',
                                       'Anuncio PSR', 'provider-instance-token', jid, lid, 'hiddenSecondItem')
    expect(logged_parameters.first.to_json).not_to include('Quero saber mais sobre o seguro', 'provider-instance-token', jid, lid)
  end

  it 'keeps returning 200 OK when payload schema logging raises internally' do
    allow(Rails.logger).to receive(:warn)
    allow(Ryze::PayloadSchemaLogger).to receive(:new).and_raise(StandardError, 'unexpected')

    with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') do
      post_event(payload.deep_merge(data: { message: { type: 'text', content: 'Oi' } }))
    end

    expect(response).to have_http_status(:ok)
    expect(Rails.logger).to have_received(:warn).with('Ryze payload schema log failed (StandardError)')
  end

  it 'does not log payload schema when disabled or when direction is outgoing' do
    schema_logs = []
    allow(Rails.logger).to receive(:info).and_call_original
    allow(Rails.logger).to receive(:info).with(/\ARyze payload schema /) { |line| schema_logs << line }
    text_payload = payload.deep_merge(data: { message: { type: 'text', content: 'Oi' } })

    with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'false') { post_event(text_payload) }
    with_modified_env(RYZE_LOG_PAYLOAD_SCHEMA: 'true') { post_event(text_payload.deep_merge(data: { direction: 'outgoing' })) }

    expect(response).to have_http_status(:ok)
    expect(schema_logs).to be_empty
  end

  it 'returns service unavailable when the configured inbox is not an API inbox' do
    non_api_inbox = create(:inbox)
    headers = { 'CONTENT_TYPE' => 'application/json', 'Authorization' => "Bearer #{secret}" }

    with_modified_env(
      RYZE_WEBHOOK_SECRET: secret,
      RYZE_INSTANCE_NAME: instance_name,
      RYZE_INBOX_ID: non_api_inbox.id.to_s
    ) do
      post '/webhooks/ryze', params: payload.to_json, headers: headers
    end

    expect(response).to have_http_status(:service_unavailable)
  end

  it 'rejects a relevant event without the original message identifier' do
    stub_change_service
    malformed_payload = payload.deep_dup
    malformed_payload[:data].delete(:id)

    post_event(malformed_payload)

    expect(response).to have_http_status(:bad_request)
  end

  it 'rejects an edit without valid text and edit timestamp' do
    stub_change_service
    malformed_payload = payload.deep_dup
    malformed_payload.dig(:data, :message)[:content] = nil
    malformed_payload.dig(:data, :message, :edit)[:timestamp] = 'not-a-timestamp'
    malformed_payload[:data][:timestamp] = 'also-not-a-timestamp'

    post_event(malformed_payload)

    expect(response).to have_http_status(:bad_request)
  end

  it 'rejects a relevant event without WhatsApp chat identifiers' do
    stub_change_service
    malformed_payload = payload.deep_dup
    malformed_payload[:data][:chat] = { jid: '', lid: '' }

    post_event(malformed_payload)

    expect(response).to have_http_status(:bad_request)
  end

  it 'asks Ryze to retry when the original message has not arrived in Chatwoot yet' do
    service = instance_double(Ryze::IncomingMessageChange)
    allow(service).to receive(:perform).and_raise(ActiveRecord::RecordNotFound)
    allow(Ryze::IncomingMessageChange).to receive(:new).and_return(service)

    post_event(payload)

    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers['Retry-After']).to be_present
  end

  it 'returns conflict when the original message identifier is ambiguous' do
    service = instance_double(Ryze::IncomingMessageChange)
    allow(service).to receive(:perform).and_raise(ActiveRecord::SoleRecordExceeded)
    allow(Ryze::IncomingMessageChange).to receive(:new).and_return(service)

    post_event(payload)

    expect(response).to have_http_status(:conflict)
  end

  context 'when PSR lead attribution is evaluated' do
    let(:ad_source_id) { 'ryze-ad-msg-90' }
    let(:ad_payload) do
      {
        event: 'message.exchange',
        instanceData: { instance: instance_name },
        data: {
          id: ad_source_id,
          direction: 'incoming',
          timestamp: '2026-11-29T19:00:00Z',
          chat: { jid: jid, lid: lid, type: 'private' },
          message: {
            type: 'text',
            content: 'Quero cotar seguro',
            adOrigin: {
              sourceId: 'ad-99',
              sourceApp: 'instagram',
              sourceUrl: 'https://instagram.com/p/psr90',
              ctwaClid: 'ctwa-99',
              title: 'Campanha Europa'
            }
          }
        }
      }
    end

    after do
      Redis::Alfred.delete("PSR_RYZE_AD_ORIGIN:#{Digest::SHA256.hexdigest(ad_source_id)}")
      Redis::Alfred.delete("PSR_ATTRIBUTION_DEFS:#{account.id}:v1")
    end

    it 'does zero Redis/job work when PSR_ATTRIBUTION_ENABLED is disabled' do
      allow(Redis::Alfred).to receive(:set)

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
        expect { post_event(ad_payload) }.not_to have_enqueued_job(Ryze::ApplyAdOriginJob)
      end

      expect(response).to have_http_status(:ok)
      expect(Redis::Alfred).not_to have_received(:set)
    end

    it 'enqueues Ryze::ApplyAdOriginJob once on replay and attributes contact, conversation, and message' do
      conversation = create(:conversation, account: account, inbox: inbox, additional_attributes: { whatsapp_jid: jid })
      message = create(:message, account: account, inbox: inbox, conversation: conversation,
                                 message_type: :incoming, source_id: ad_source_id)

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        expect do
          perform_enqueued_jobs(only: Ryze::ApplyAdOriginJob) do
            post_event(ad_payload)
            post_event(ad_payload)
          end
        end.to change(CustomAttributeDefinition, :count).by(18)
      end

      expect(response).to have_http_status(:ok)
      expect(conversation.contact.reload.custom_attributes).to include('lead_origin_channel' => 'meta_ads', 'lead_ad_id' => 'ad-99')
      expect(conversation.reload.additional_attributes['referral']).to include('source_url' => 'https://instagram.com/p/psr90')
      expect(message.reload.content_attributes['referral']).to include('ctwa_clid' => 'ctwa-99')
    end

    it 'does not enqueue for organic entryPointSource-only payloads' do
      organic_payload = ad_payload.deep_dup
      organic_payload[:data][:message][:adOrigin] = { entryPointSource: 'qr_code', entryPointDelaySeconds: 5 }

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        expect { post_event(organic_payload) }.not_to have_enqueued_job(Ryze::ApplyAdOriginJob)
      end

      expect(response).to have_http_status(:ok)
    end

    it 'still returns 200 OK when Redis fails during attribution dedup' do
      allow(Redis::Alfred).to receive(:set).and_raise(Redis::CannotConnectError)
      allow(Rails.logger).to receive(:warn)

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        post_event(ad_payload)
      end

      expect(response).to have_http_status(:ok)
      expect(Rails.logger).to have_received(:warn).with(/Ryze ad origin attribution could not be queued/)
    end

    it 'releases the dedup key when perform_later fails so webhook replay can enqueue' do
      allow(Ryze::ApplyAdOriginJob).to receive(:perform_later).and_raise(ActiveJob::EnqueueError)
      allow(Rails.logger).to receive(:warn)

      with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
        post_event(ad_payload)
      end

      dedup_key = "PSR_RYZE_AD_ORIGIN:#{Digest::SHA256.hexdigest(ad_source_id)}"
      expect(response).to have_http_status(:ok)
      expect(Redis::Alfred.get(dedup_key)).to be_nil
    end
  end

  context 'when self-healing missing whatsapp_jid from verified webhooks' do
    let(:contact) { create(:contact, account: account, phone_number: '+5511999999999') }
    let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5511999999999') }
    let(:text_payload) do
      {
        event: 'message.exchange',
        instanceData: { instance: instance_name },
        data: {
          id: 'WA-HEAL-1',
          direction: 'incoming',
          timestamp: '2026-12-20T12:00:00Z',
          chat: { jid: jid, lid: lid, type: 'private' },
          message: { type: 'text', content: 'Ola' }
        }
      }
    end

    it 'heals whatsapp_jid on a direct conversation missing it without granting Ryze::HistoryBinding' do
      conversation = create(
        :conversation,
        account: account,
        inbox: inbox,
        contact: contact,
        contact_inbox: contact_inbox,
        additional_attributes: { 'umbler_historical_import' => true }
      )

      with_modified_env(
        RYZE_WEBHOOK_SECRET: secret,
        RYZE_INSTANCE_NAME: instance_name,
        RYZE_INBOX_ID: inbox.id.to_s,
        RYZE_DIRECT_INBOX_ENABLED: 'true',
        RYZE_EDIT_API_TOKEN: 'edit-token',
        RYZE_HISTORY_BINDING_SECRET: 'test-only-binding-secret'
      ) do
        post_event(text_payload)

        expect(response).to have_http_status(:ok)
        expect(conversation.reload.additional_attributes).to eq(
          'umbler_historical_import' => true,
          'whatsapp_jid' => jid
        )
        expect(Ryze::OutgoingEditEligibility.pilot_conversation?(conversation)).to be(true)
        expect(Ryze::HistoryBinding.verified?(conversation)).to be(false)
      end
    end

    it 'never binds a duplicate whatsapp_jid or writes when RYZE_DIRECT_INBOX_ENABLED is false' do
      target = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox)
      create(:message, account: account, inbox: inbox, conversation: target, message_type: :incoming, source_id: 'WA-HEAL-1')

      with_modified_env(RYZE_DIRECT_INBOX_ENABLED: 'false') { post_event(text_payload) }
      expect(response).to have_http_status(:ok)
      expect(target.reload.additional_attributes['whatsapp_jid']).to be_nil

      create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => jid })
      with_modified_env(RYZE_DIRECT_INBOX_ENABLED: 'true') { post_event(text_payload) }
      expect(response).to have_http_status(:ok)
      expect(target.reload.additional_attributes['whatsapp_jid']).to be_nil
    end
  end
end
