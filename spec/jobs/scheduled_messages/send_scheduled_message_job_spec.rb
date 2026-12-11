require 'rails_helper'

RSpec.describe ScheduledMessages::SendScheduledMessageJob do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }

  describe 'channel delivery contracts' do
    it 'delivers API inbox scheduled messages through WebhookJob' do
      channel_api = create(:channel_api, account: account, webhook_url: 'https://hooks.example.com/inbox')
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      sm = create(:scheduled_message, conversation: conversation, author: user, content: 'API ping', scheduled_at: 1.minute.from_now)

      travel_to(5.minutes.from_now) do
        perform_enqueued_jobs(only: EventDispatcherJob) do
          described_class.perform_now(sm.id)
        end
      end

      expect(sm.reload.status).to eq('sent')
      expect(sm.message).to be_present
      expect(sm.message.additional_attributes['scheduled_message_id']).to eq(sm.id)
      expect(WebhookJob).to have_been_enqueued.with('https://hooks.example.com/inbox', hash_including(event: 'message_created'), :api_inbox_webhook,
                                                    anything)
    end

    it 'delivers Ryze pilot messages via Ryze::DeliverOutboundMessageJob and syncs async failure' do
      channel_api = create(:channel_api, account: account)
      bridge = create(:user, account: account)
      chat_jid = '5511999999999@s.whatsapp.net'
      conversation = create(:conversation, account: account, inbox: channel_api.inbox, additional_attributes: { 'whatsapp_jid' => chat_jid })
      sm = create(:scheduled_message, conversation: conversation, author: user, content: 'Ryze hello', scheduled_at: 1.minute.from_now)

      with_modified_env(
        RYZE_INSTANCE_NAME: 'test-instance', RYZE_WEBHOOK_SECRET: 'test-secret',
        RYZE_EDIT_API_TOKEN: 'test-token', RYZE_INBOX_ID: channel_api.inbox.id.to_s,
        RYZE_PILOT_CHAT_JID: chat_jid, RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
        RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
      ) do
        travel_to(5.minutes.from_now) do
          perform_enqueued_jobs(only: EventDispatcherJob) do
            described_class.perform_now(sm.id)
          end
        end

        expect(Ryze::DeliverOutboundMessageJob).to have_been_enqueued.with(sm.reload.message_id, 1)

        client = instance_double(Ryze::Client)
        allow(Ryze::Client).to receive(:new).and_return(client)
        rejected_response = instance_double(Net::HTTPResponse, code: '422', body: { success: false, message: 'Invalid JID' }.to_json)
        allow(client).to receive(:post).and_return(rejected_response)

        Ryze::DeliverOutboundMessageJob.perform_now(sm.message_id, 1)

        expect(sm.reload.status).to eq('failed')
        expect(sm.failure_reason).to eq('ryze_delivery_failed')
        expect(conversation.messages.activity.count).to eq(1)
      end
    end

    it 'confirms Ryze direct scheduled text when Ryze responds with direction sent without failure activity' do
      channel_api = create(:channel_api, account: account)
      bridge = create(:user, account: account)
      chat_jid = '5511999999999@s.whatsapp.net'
      conversation = create(:conversation, account: account, inbox: channel_api.inbox, additional_attributes: { 'whatsapp_jid' => chat_jid })
      sm = create(:scheduled_message, conversation: conversation, author: user, content: 'teste da mensagem de teste',
                                      scheduled_at: 1.minute.from_now)

      with_modified_env(
        RYZE_INSTANCE_NAME: 'test-instance', RYZE_WEBHOOK_SECRET: 'test-secret',
        RYZE_EDIT_API_TOKEN: 'test-token', RYZE_INBOX_ID: channel_api.inbox.id.to_s,
        RYZE_PILOT_CHAT_JID: chat_jid, RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
        RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
      ) do
        travel_to(5.minutes.from_now) do
          perform_enqueued_jobs(only: EventDispatcherJob) do
            described_class.perform_now(sm.id)
          end
        end

        message = sm.reload.message
        tracking_source = Ryze::OutboundMessageCorrelation.new(message).tracking_source
        client = instance_double(Ryze::Client)
        allow(Ryze::Client).to receive(:new).and_return(client)
        ok_body = {
          success: true,
          status: 'sent',
          data: {
            messageId: '3EB0SCHED123', direction: 'sent', messageType: 'text',
            source: tracking_source, content: 'teste da mensagem de teste', chat: { jid: chat_jid }
          }
        }.to_json
        allow(client).to receive(:post).and_return(instance_double(Net::HTTPResponse, code: '200', body: ok_body))

        Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)

        expect(sm.reload).to have_attributes(status: 'sent', failure_reason: nil)
        expect(message.reload).to have_attributes(status: 'sent', source_id: '3EB0SCHED123', external_error: nil)
        expect(message.additional_attributes['scheduled_message_id']).to eq(sm.id)
        expect(Ryze::OutboundDelivery.confirmed?(message)).to be(true)
        expect(conversation.messages.activity.count).to eq(0)
      end
    end

    it 'recovers scheduled message to sent when Ryze webhook confirms after a transient timeout' do
      channel_api = create(:channel_api, account: account)
      bridge = create(:user, account: account)
      chat_jid = '5511999999999@s.whatsapp.net'
      conversation = create(:conversation, account: account, inbox: channel_api.inbox, additional_attributes: { 'whatsapp_jid' => chat_jid })
      sm = create(:scheduled_message, conversation: conversation, author: user, content: 'Timeout recovery', scheduled_at: 1.minute.from_now)

      with_modified_env(
        RYZE_INSTANCE_NAME: 'test-instance', RYZE_WEBHOOK_SECRET: 'test-secret',
        RYZE_EDIT_API_TOKEN: 'test-token', RYZE_INBOX_ID: channel_api.inbox.id.to_s,
        RYZE_PILOT_CHAT_JID: chat_jid, RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
        RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
      ) do
        travel_to(5.minutes.from_now) { described_class.perform_now(sm.id) }

        message = sm.reload.message
        client = instance_double(Ryze::Client)
        allow(Ryze::Client).to receive(:new).and_return(client)
        allow(client).to receive(:post).and_raise(Ryze::Client::ConnectionError)

        Ryze::DeliverOutboundMessageJob.perform_now(message.id, 1)
        expect(sm.reload).to have_attributes(status: 'failed', failure_reason: 'ryze_delivery_unknown')

        tracking_source = Ryze::OutboundMessageCorrelation.new(message).tracking_source
        webhook_event = instance_double(
          Ryze::WebhookEvent,
          source_id: '3EB0RECOVER1', tracking_source: tracking_source, content: 'Timeout recovery',
          chat_ids: [chat_jid], message_type: 'text'
        )
        expect(Ryze::OutboundDelivery.confirm_event!(inbox: channel_api.inbox, event: webhook_event, pilot_chat_id: chat_jid)).to eq(:confirmed)

        expect(message.reload).to have_attributes(status: 'sent', source_id: '3EB0RECOVER1', external_error: nil)
        expect(sm.reload).to have_attributes(status: 'sent', failure_reason: nil, failed_at: nil)
      end
    end

    it 'delivers approved WhatsApp template scheduled messages via SendReplyJob' do
      channel_whatsapp = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false)
      conversation = create(:conversation, account: account, inbox: channel_whatsapp.inbox)
      template_params = {
        'name' => 'sample_shipping_confirmation',
        'language' => 'en_US',
        'namespace' => '23423423_2342423_324234234_2343224',
        'processed_params' => { 'body' => { '1' => '2' } }
      }
      sm = create(:scheduled_message, conversation: conversation, author: user, content: nil,
                                      template_params: template_params, scheduled_at: 1.minute.from_now)

      travel_to(5.minutes.from_now) do
        described_class.perform_now(sm.id)
      end

      expect(sm.reload.status).to eq('sent')
      expect(sm.message.additional_attributes['template_params']).to include('name' => 'sample_shipping_confirmation')
      expect(SendReplyJob).to have_been_enqueued.with(sm.message_id)
    end
  end

  describe 'concurrency, retry, and reply hold guards' do
    it 'creates only one Message and one next occurrence when executed twice' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      recurring = create(:recurring_scheduled_message, conversation: conversation, author: user)
      sm = create(:scheduled_message, conversation: conversation, author: user,
                                      recurring_scheduled_message: recurring, scheduled_at: 1.minute.from_now)

      travel_to(5.minutes.from_now) do
        expect do
          2.times { described_class.perform_now(sm.id) }
        end.to change { conversation.messages.outgoing.count }.by(1)
      end

      expect(recurring.reload.occurrences_sent).to eq(1)
      expect(recurring.scheduled_messages.pending.count).to eq(1)
    end

    it 'retries failure without message_id by dispatching once without duplicating recurrence' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      recurring = create(:recurring_scheduled_message, conversation: conversation, author: user)
      sm = create(:scheduled_message, conversation: conversation, author: user,
                                      recurring_scheduled_message: recurring, scheduled_at: 1.minute.from_now)

      allow(Messages::MessageBuilder).to receive(:new).and_raise(StandardError, 'Transient builder failure')
      travel_to(5.minutes.from_now) { described_class.perform_now(sm.id) }

      expect(sm.reload.status).to eq('failed')
      expect(sm.message_id).to be_nil
      expect(recurring.scheduled_messages.pending.count).to eq(1)

      allow(Messages::MessageBuilder).to receive(:new).and_call_original
      result = ScheduledMessages::RetryService.new(sm).perform

      expect(result[:ok]).to be(true)
      expect(sm.reload.status).to eq('sent')
      expect(sm.message_id).to be_present
      expect(recurring.scheduled_messages.pending.count).to eq(1)
    end

    it 'retries existing failed message without creating a duplicate Message and handles ryze_retry_unavailable' do
      channel_api = create(:channel_api, account: account)
      bridge = create(:user, account: account)
      chat_jid = '5511999999999@s.whatsapp.net'
      conversation = create(:conversation, account: account, inbox: channel_api.inbox, additional_attributes: { 'whatsapp_jid' => chat_jid })
      sm = create(:scheduled_message, conversation: conversation, author: user, content: 'Retry me', scheduled_at: 1.minute.from_now)

      with_modified_env(
        RYZE_INSTANCE_NAME: 'test-instance', RYZE_WEBHOOK_SECRET: 'test-secret',
        RYZE_EDIT_API_TOKEN: 'test-token', RYZE_INBOX_ID: channel_api.inbox.id.to_s,
        RYZE_PILOT_CHAT_JID: chat_jid, RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
        RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
      ) do
        travel_to(5.minutes.from_now) { described_class.perform_now(sm.id) }
        original_message = sm.reload.message

        delivery = original_message.additional_attributes['ryze_outbound_delivery'].merge('state' => 'unknown')
        original_message.update!(
          additional_attributes: original_message.additional_attributes.merge('ryze_outbound_delivery' => delivery),
          status: :failed,
          external_error: 'ryze_delivery_unknown'
        )

        unavailable = ScheduledMessages::RetryService.new(sm.reload).perform
        expect(unavailable).to eq(ok: false, error_code: :ryze_retry_unavailable)

        rejected_delivery = delivery.merge('state' => 'rejected')
        original_message.update!(additional_attributes: original_message.additional_attributes.merge('ryze_outbound_delivery' => rejected_delivery))

        expect do
          retried = ScheduledMessages::RetryService.new(sm.reload).perform
          expect(retried[:ok]).to be(true)
        end.not_to change(Message, :count)

        expect(sm.reload.message_id).to eq(original_message.id)
        expect(sm.status).to eq('sent')
      end
    end

    it 'holds and cancels recurrence in dispatch race check when reply occurred before scheduled_at' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      recurring = create(:recurring_scheduled_message, conversation: conversation, author: user, hold_on_reply: true)
      sm = create(:scheduled_message, conversation: conversation, author: user, recurring_scheduled_message: recurring,
                                      scheduled_at: 10.minutes.from_now, hold_on_reply: true)

      create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: channel_api.inbox,
                       additional_attributes: { 'ryze_historical_sync' => true })
      expect(sm.reload.status).to eq('pending')

      reply = create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: channel_api.inbox,
                               created_at: 2.minutes.from_now)
      sm.perform_lifecycle_update!(status: :pending, held_at: nil, held_by_message_id: nil, status_reason: nil)
      recurring.perform_lifecycle_update!(status: :active, cancelled_at: nil, cancellation_reason: nil)

      travel_to(15.minutes.from_now) do
        expect do
          described_class.perform_now(sm.id)
        end.not_to(change { conversation.messages.outgoing.count })
      end

      expect(sm.reload.status).to eq('held')
      expect(sm.held_by_message_id).to eq(reply.id)
      expect(recurring.reload.status).to eq('cancelled')
    end

    it 'dispatches a held message after rescheduling without re-holding on the prior customer reply' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      base_time = Time.zone.parse('2026-12-08 17:53:00 UTC')

      sm = travel_to(base_time) do
        create(:scheduled_message, conversation: conversation, author: user, scheduled_at: base_time + 7.minutes, hold_on_reply: true)
      end

      travel_to(base_time + 2.minutes) do
        create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: channel_api.inbox)
      end
      expect(sm.reload.status).to eq('held')
      activity_count_after_initial_hold = conversation.messages.activity.count

      travel_to(base_time + 3.minutes) do
        sm.update!(status: :pending, scheduled_at: base_time + 9.minutes, held_at: nil, held_by_message_id: nil, status_reason: nil)
      end

      travel_to(base_time + 10.minutes) do
        expect do
          described_class.perform_now(sm.id)
        end.to change { conversation.messages.outgoing.count }.by(1)
      end

      expect(sm.reload.status).to eq('sent')
      expect(sm.message_id).to be_present
      expect(conversation.messages.activity.count).to eq(activity_count_after_initial_hold)
    end

    it 'holds a rescheduled message again if a new customer reply arrives after the reschedule' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      base_time = Time.zone.parse('2026-12-08 17:53:00 UTC')

      sm = travel_to(base_time) do
        create(:scheduled_message, conversation: conversation, author: user, scheduled_at: base_time + 7.minutes, hold_on_reply: true)
      end

      travel_to(base_time + 2.minutes) do
        create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: channel_api.inbox)
      end
      expect(sm.reload.status).to eq('held')

      travel_to(base_time + 3.minutes) do
        sm.update!(status: :pending, scheduled_at: base_time + 9.minutes, held_at: nil, held_by_message_id: nil, status_reason: nil)
      end

      new_reply = travel_to(base_time + 5.minutes) do
        create(:message, message_type: :incoming, conversation: conversation, account: account, inbox: channel_api.inbox)
      end
      # Simulate missed live callback to exercise DispatchService race check against the new reply
      travel_to(base_time + 3.minutes) do
        sm.perform_lifecycle_update!(status: :pending, held_at: nil, held_by_message_id: nil, status_reason: nil)
      end

      travel_to(base_time + 10.minutes) do
        expect do
          described_class.perform_now(sm.id)
        end.not_to(change { conversation.messages.outgoing.count })
      end

      expect(sm.reload.status).to eq('held')
      expect(sm.held_by_message_id).to eq(new_reply.id)
    end

    it 'retries an existing failed Channel::Api message via WebhookJob without creating a second Message' do
      channel_api = create(:channel_api, account: account, webhook_url: 'https://hooks.example.com/inbox')
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      failed_message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        conversation: conversation,
        account: account,
        inbox: channel_api.inbox,
        sender: user,
        content_attributes: { external_error: '502 Bad Gateway' }
      )
      sm = create(
        :scheduled_message,
        :failed,
        conversation: conversation,
        author: user,
        message: failed_message,
        failure_reason: '502 Bad Gateway'
      )

      expect do
        perform_enqueued_jobs(only: EventDispatcherJob) do
          result = ScheduledMessages::RetryService.new(sm).perform
          expect(result[:ok]).to be(true)
        end
      end.not_to change(Message, :count)

      expect(sm.reload.status).to eq('sent')
      expect(sm.message_id).to eq(failed_message.id)
      expect(WebhookJob).to have_been_enqueued.with('https://hooks.example.com/inbox', hash_including(event: 'message_updated'), :api_inbox_webhook,
                                                    anything)
    end

    it 'returns not_failed when retrying a non-failed scheduled message' do
      channel_api = create(:channel_api, account: account)
      conversation = create(:conversation, account: account, inbox: channel_api.inbox)
      sm = create(:scheduled_message, :sent, conversation: conversation, author: user)

      expect(ScheduledMessages::RetryService.new(sm).perform).to eq(ok: false, error_code: :not_failed)
    end

    it 'retries failed Channel::Whatsapp message by clearing source_id and enqueuing SendReplyJob' do
      channel_whatsapp = create(:channel_whatsapp, account: account, sync_templates: false, validate_provider_config: false)
      conversation = create(:conversation, account: account, inbox: channel_whatsapp.inbox)
      failed_message = create(
        :message,
        message_type: :outgoing,
        status: :failed,
        source_id: 'wamid.failed1',
        conversation: conversation,
        account: account,
        inbox: channel_whatsapp.inbox,
        sender: user,
        content_attributes: { external_error: 'Rate limit' }
      )
      sm = create(:scheduled_message, :failed, conversation: conversation, author: user, message: failed_message, failure_reason: 'Rate limit')

      expect do
        result = ScheduledMessages::RetryService.new(sm).perform
        expect(result[:ok]).to be(true)
      end.to have_enqueued_job(SendReplyJob).with(failed_message.id).once.and not_change(Message, :count)

      expect(failed_message.reload.source_id).to be_nil
      expect(failed_message.status).to eq('sent')
      expect(sm.reload.status).to eq('sent')
    end
  end
end
