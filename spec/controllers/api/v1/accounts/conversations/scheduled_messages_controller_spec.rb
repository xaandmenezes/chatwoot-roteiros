require 'rails_helper'

RSpec.describe 'Conversation Scheduled Messages API', type: :request do
  let!(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let!(:inbox) { create(:inbox, account: account, channel: create(:channel_api, account: account)) }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let!(:outside_agent) { create(:user, account: account, role: :agent) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }

  let(:base_url) do
    api_v1_account_conversation_scheduled_messages_url(account_id: account.id, conversation_id: conversation.display_id)
  end

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  describe 'GET /scheduled_messages' do
    let!(:later_sm) do
      create(:scheduled_message, :with_attachment, account: account, inbox: inbox, conversation: conversation,
                                                   author: agent, content: 'Later', scheduled_at: 3.hours.from_now)
    end
    let!(:earlier_sm) do
      create(:scheduled_message, account: account, inbox: inbox, conversation: conversation,
                                 author: agent, content: 'Earlier', scheduled_at: 1.hour.from_now)
    end

    it 'returns chronologically ordered payload with timezone and transport capabilities meta' do
      get base_url, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['meta']).to eq(
        'timezone' => 'America/Sao_Paulo',
        'capabilities' => {
          'free_message' => true,
          'recurrence' => true,
          'approved_templates' => false,
          'transport' => 'ryze_api',
          'approved_templates_count' => 0
        }
      )
      expect(body['payload'].map { |item| item['id'] }).to eq([earlier_sm.id, later_sm.id])
      expect(body['payload'].first['conversation_id']).to eq(conversation.display_id)
      expect(body['payload'].last['attachment']['filename']).to eq('avatar.png')
      expect(body['payload'].last['attachment']['data_url']).to be_present
      expect(body['payload'].last['author']['id']).to eq(agent.id)
    end

    it 'denies unauthenticated users, agents without inbox access, and restricted-inbox non-assignees' do
      get base_url, as: :json
      expect(response).to have_http_status(:unauthorized)

      get base_url, headers: outside_agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)

      create(:inbox_member, inbox: inbox, user: outside_agent)
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get base_url, headers: outside_agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unauthorized)
      end
    end

    it 'returns not_found for cross-account conversation access' do
      other_account = create(:account)
      other_admin = create(:user, account: other_account, role: :administrator)

      get api_v1_account_conversation_scheduled_messages_url(account_id: other_account.id, conversation_id: conversation.display_id),
          headers: other_admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /scheduled_messages' do
    let(:future_iso) { 2.hours.from_now.change(usec: 0).iso8601 }

    it 'creates a pending scheduled message, enqueues SendScheduledMessageJob, and dispatches created event' do
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        post base_url,
             params: { content: 'Follow up with client', scheduled_at: future_iso, hold_on_reply: true },
             headers: agent.create_new_auth_token, as: :json
      end.to change(ScheduledMessage, :count).by(1)
                                             .and have_enqueued_job(ScheduledMessages::SendScheduledMessageJob)

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['status']).to eq('pending')
      expect(body['content']).to eq('Follow up with client')
      expect(body['timezone']).to eq('America/Sao_Paulo')
      expect(body['conversation_id']).to eq(conversation.display_id)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_CREATED,
        kind_of(Time),
        hash_including(scheduled_message: kind_of(ScheduledMessage), conversation: conversation)
      )
    end

    it 'allows creating a draft without scheduled_at' do
      post base_url,
           params: { content: 'Draft copy', status: 'draft' },
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('draft')
      expect(response.parsed_body['scheduled_at']).to be_nil
    end

    it 'accepts multipart FormData with attachment and JSON string template_params on WhatsApp Cloud' do
      wa_channel = create(
        :channel_whatsapp,
        account: account,
        provider: 'whatsapp_cloud',
        sync_templates: false,
        validate_provider_config: false,
        message_templates: [
          {
            'name' => 'tour_reminder',
            'language' => 'pt_BR',
            'status' => 'APPROVED',
            'category' => 'UTILITY',
            'components' => [{ 'type' => 'BODY', 'text' => 'Ola {{1}}' }]
          }
        ]
      )
      wa_inbox = wa_channel.inbox
      create(:inbox_member, inbox: wa_inbox, user: agent)
      wa_conversation = create(:conversation, account: account, inbox: wa_inbox, assignee: agent)
      wa_url = api_v1_account_conversation_scheduled_messages_url(account_id: account.id, conversation_id: wa_conversation.display_id)
      upload = fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png')
      template_json = {
        name: 'tour_reminder',
        language: 'pt_BR',
        processed_params: { body: { '1' => 'Maria' } }
      }.to_json

      post wa_url,
           params: {
             content: 'Ola Maria',
             scheduled_at: future_iso,
             hold_on_reply: 'false',
             template_params: template_json,
             attachment: upload
           },
           headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['hold_on_reply']).to be(false)
      expect(body['template_params']['name']).to eq('tour_reminder')
      expect(body['attachment']['filename']).to eq('avatar.png')
    end

    it 'returns 422 on past scheduled_at, unparseable scheduled_at, invalid status, bad JSON, or unsupported template' do
      post base_url, params: { content: 'Late', scheduled_at: 10.minutes.ago.iso8601 }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      post base_url, params: { content: 'Bad date', scheduled_at: 'not-a-date' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['message']).to eq(I18n.t('errors.scheduled_messages.invalid_scheduled_at'))

      post base_url, params: { content: 'Spoof', scheduled_at: future_iso, status: 'sent' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      post base_url, params: { content: 'Bad json', scheduled_at: future_iso, template_params: '{bad' },
                     headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      post base_url, params: { content: 'Tpl', scheduled_at: future_iso, template_params: { name: 'x', language: 'en' } },
                     headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'PATCH /scheduled_messages/:id' do
    it 'updates content, normalizes template_params nil to {}, detaches attachment, and dispatches updated event' do
      sm = create(:scheduled_message, :with_attachment, account: account, inbox: inbox, conversation: conversation, author: agent)
      new_time = 4.hours.from_now.change(usec: 0)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        patch api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
              params: { content: 'Updated body', scheduled_at: new_time.iso8601, template_params: nil, remove_attachment: true },
              headers: agent.create_new_auth_token, as: :json
      end.to have_enqueued_job(ScheduledMessages::SendScheduledMessageJob)

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['content']).to eq('Updated body')
      expect(body['template_params']).to eq({})
      expect(body['attachment']).to be_nil
      expect(sm.reload.attachment).not_to be_attached
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_UPDATED,
        kind_of(Time),
        hash_including(scheduled_message: sm, conversation: conversation)
      )
    end

    it 'transitions a held scheduled message back to pending when rescheduled without explicit status' do
      reply = create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming)
      sm = create(:scheduled_message, :held, account: account, inbox: inbox, conversation: conversation,
                                             author: agent, held_by_message: reply)
      new_time = 3.hours.from_now.change(usec: 0)

      expect do
        patch api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
              params: { content: 'Rescheduled', scheduled_at: new_time.iso8601 },
              headers: agent.create_new_auth_token, as: :json
      end.to have_enqueued_job(ScheduledMessages::SendScheduledMessageJob)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('pending')
      expect(response.parsed_body['held_at']).to be_nil
      expect(response.parsed_body['held_by_message_id']).to be_nil
      expect(response.parsed_body['status_reason']).to be_nil
    end

    it 'rejects editing sent messages and preserves attachments' do
      sm = create(:scheduled_message, :sent, :with_attachment, account: account, inbox: inbox, conversation: conversation, author: agent)

      patch api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
            params: { content: 'Nope', remove_attachment: true },
            headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(sm.reload.attachment).to be_attached
    end
  end

  describe 'POST /scheduled_messages/:id/cancel' do
    it 'cancels a pending scheduled message without setting a default status_reason and dispatches updated event' do
      sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      post cancel_api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('cancelled')
      expect(response.parsed_body['cancelled_at']).to be_present
      expect(response.parsed_body['status_reason']).to be_nil
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_UPDATED,
        kind_of(Time),
        hash_including(scheduled_message: sm, conversation: conversation)
      )
    end

    it 'rejects cancelling a sent scheduled message with 422' do
      sm = create(:scheduled_message, :sent, account: account, inbox: inbox, conversation: conversation, author: agent)

      post cancel_api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'POST /scheduled_messages/:id/retry' do
    it 'retries a failed scheduled message via RetryService and returns the updated record' do
      sm = create(:scheduled_message, :failed, account: account, inbox: inbox, conversation: conversation, author: agent)

      post retry_api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('sent')
      expect(response.parsed_body['message_id']).to be_present
    end

    it 'returns 422 with error_code when the message is not failed' do
      sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)

      post retry_api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
           headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error_code']).to eq('not_failed')
      expect(response.parsed_body['message']).to eq(I18n.t('errors.scheduled_messages.retry_not_failed'))
    end
  end

  describe 'DELETE /scheduled_messages/:id' do
    it 'deletes a pending scheduled message and dispatches scheduled_message.deleted' do
      sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        delete api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sm.id),
               headers: agent.create_new_auth_token, as: :json
      end.to change(ScheduledMessage, :count).by(-1)

      expect(response).to have_http_status(:no_content)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_DELETED,
        kind_of(Time),
        hash_including(
          scheduled_message_data: hash_including(id: sm.id, conversation_id: conversation.display_id, account_id: account.id),
          conversation: conversation
        )
      )
    end

    it 'rejects deleting sent or processing scheduled messages with 422' do
      sent_sm = create(:scheduled_message, :sent, account: account, inbox: inbox, conversation: conversation, author: agent)
      processing_sm = create(:scheduled_message, :processing, account: account, inbox: inbox, conversation: conversation, author: agent)

      delete api_v1_account_conversation_scheduled_message_url(account_id: account.id, conversation_id: conversation.display_id, id: sent_sm.id),
             headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      delete api_v1_account_conversation_scheduled_message_url(
        account_id: account.id, conversation_id: conversation.display_id, id: processing_sm.id
      ), headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
