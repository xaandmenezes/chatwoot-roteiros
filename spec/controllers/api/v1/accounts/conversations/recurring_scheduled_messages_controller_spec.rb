require 'rails_helper'

RSpec.describe 'Conversation Recurring Scheduled Messages API', type: :request do
  let!(:account) { create(:account, locale: :pt_BR, reporting_timezone: 'America/Sao_Paulo') }
  let!(:inbox) { create(:inbox, account: account, channel: create(:channel_api, account: account)) }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let!(:outside_agent) { create(:user, account: account, role: :agent) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }

  let(:base_url) do
    api_v1_account_conversation_recurring_scheduled_messages_url(account_id: account.id, conversation_id: conversation.display_id)
  end
  let(:future_iso) { 2.hours.from_now.change(usec: 0).iso8601 }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  describe 'GET /recurring_scheduled_messages' do
    let!(:recurring) do
      create(:recurring_scheduled_message, :weekly, account: account, inbox: inbox, conversation: conversation, author: agent)
    end
    let!(:pending_sm) do
      create(:scheduled_message, account: account, inbox: inbox, conversation: conversation,
                                 author: agent, recurring_scheduled_message: recurring, scheduled_at: 3.hours.from_now)
    end

    it 'returns payload with localized recurrence_description, pending occurrence, and meta' do
      get base_url, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['meta']).to include('timezone' => 'America/Sao_Paulo', 'capabilities' => hash_including('recurrence' => true))
      record = body['payload'].first
      expect(record).to include(
        'id' => recurring.id,
        'pending_scheduled_message' => hash_including('id' => pending_sm.id),
        'scheduled_messages' => [hash_including('id' => pending_sm.id)]
      )
      expect(record['recurrence_description']).to include('Segunda-feira')
    end

    it 'denies unauthorized users and isolates cross-account requests' do
      get base_url, headers: outside_agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)

      other_account = create(:account)
      other_admin = create(:user, account: other_account, role: :administrator)
      get api_v1_account_conversation_recurring_scheduled_messages_url(account_id: other_account.id, conversation_id: conversation.display_id),
          headers: other_admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /recurring_scheduled_messages' do
    it 'creates an active series with initial pending occurrence, enqueues job, and dispatches both events' do
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        post base_url,
             params: {
               content: 'Lembrete semanal',
               scheduled_at: future_iso,
               hold_on_reply: true,
               recurrence_rule: { frequency: 'weekly', interval: 1, week_days: [1, 3], end_type: 'after_count', end_count: 4 }
             },
             headers: agent.create_new_auth_token, as: :json
      end.to change(RecurringScheduledMessage, :count).by(1)
                                                      .and change(ScheduledMessage, :count).by(1)
                                                      .and have_enqueued_job(ScheduledMessages::SendScheduledMessageJob)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'status' => 'active',
        'pending_scheduled_message' => hash_including('status' => 'pending'),
        'scheduled_messages' => [hash_including('status' => 'pending')]
      )
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_CREATED, kind_of(Time), hash_including(conversation: conversation)
      )
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::RECURRING_SCHEDULED_MESSAGE_CREATED, kind_of(Time), hash_including(conversation: conversation)
      )
    end

    it 'accepts FormData with attachment and JSON string recurrence_rule and clones blob to initial occurrence' do
      upload = fixture_file_upload(Rails.root.join('spec/assets/avatar.png'), 'image/png')
      rule_json = { frequency: 'daily', interval: 2, end_type: 'never' }.to_json

      post base_url,
           params: {
             content: 'Com anexo',
             scheduled_at: future_iso,
             hold_on_reply: 'false',
             recurrence_rule: rule_json,
             attachment: upload
           },
           headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['hold_on_reply']).to be(false)
      expect(body['attachment']['filename']).to eq('avatar.png')
      expect(body['pending_scheduled_message']['attachment']['filename']).to eq('avatar.png')
    end

    it 'rolls back series creation and returns 422 when scheduled_at is missing, past, or recurrence_rule JSON is invalid' do
      expect do
        post base_url,
             params: { content: 'No date', recurrence_rule: { frequency: 'daily', interval: 1, end_type: 'never' } },
             headers: agent.create_new_auth_token, as: :json
      end.not_to change(RecurringScheduledMessage, :count)
      expect(response).to have_http_status(:unprocessable_entity)

      expect do
        post base_url,
             params: { content: 'Past', scheduled_at: 10.minutes.ago.iso8601,
                       recurrence_rule: { frequency: 'daily', interval: 1, end_type: 'never' } },
             headers: agent.create_new_auth_token, as: :json
      end.not_to change(RecurringScheduledMessage, :count)
      expect(response).to have_http_status(:unprocessable_entity)

      post base_url,
           params: { content: 'Bad JSON', scheduled_at: future_iso, recurrence_rule: '{invalid' },
           headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'PATCH /recurring_scheduled_messages/:id' do
    it 'updates series and syncs its pending child occurrence, normalizing template_params nil and detaching attachment' do
      recurring = create(:recurring_scheduled_message, :with_attachment, account: account, inbox: inbox,
                                                                         conversation: conversation, author: agent)
      pending_sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation,
                                              author: agent, recurring_scheduled_message: recurring, scheduled_at: 2.hours.from_now)
      pending_sm.attachment.attach(recurring.attachment.blob)
      new_time = 5.hours.from_now.change(usec: 0)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        patch api_v1_account_conversation_recurring_scheduled_message_url(
          account_id: account.id, conversation_id: conversation.display_id, id: recurring.id
        ),
              params: {
                content: 'Conteudo atualizado',
                scheduled_at: new_time.iso8601,
                template_params: nil,
                remove_attachment: true,
                recurrence_rule: { frequency: 'daily', interval: 3, end_type: 'never' }
              },
              headers: agent.create_new_auth_token, as: :json
      end.to have_enqueued_job(ScheduledMessages::SendScheduledMessageJob)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('content' => 'Conteudo atualizado', 'template_params' => {}, 'attachment' => nil)
      expect(pending_sm.reload).to have_attributes(content: 'Conteudo atualizado', scheduled_at: new_time)
      expect(pending_sm.attachment).not_to be_attached
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_UPDATED, kind_of(Time), hash_including(scheduled_message: pending_sm)
      )
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, kind_of(Time), hash_including(conversation: conversation)
      )
    end

    it 'rejects editing completed or cancelled series with 422' do
      completed = create(:recurring_scheduled_message, :completed, account: account, inbox: inbox, conversation: conversation, author: agent)

      patch api_v1_account_conversation_recurring_scheduled_message_url(
        account_id: account.id, conversation_id: conversation.display_id, id: completed.id
      ), params: { content: 'Changed' }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'POST /recurring_scheduled_messages/:id/cancel' do
    it 'cancels the active series and pending children without setting a default cancellation_reason' do
      recurring = create(:recurring_scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)
      pending_sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation,
                                              author: agent, recurring_scheduled_message: recurring)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      post cancel_api_v1_account_conversation_recurring_scheduled_message_url(
        account_id: account.id, conversation_id: conversation.display_id, id: recurring.id
      ), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      body = response.parsed_body
      expect(body['status']).to eq('cancelled')
      expect(body['cancellation_reason']).to be_nil
      expect(pending_sm.reload.status).to eq('cancelled')
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_UPDATED, kind_of(Time), hash_including(scheduled_message: pending_sm)
      )
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, kind_of(Time), hash_including(conversation: conversation)
      )
    end

    it 'rejects cancelling already cancelled or completed series with 422' do
      cancelled = create(:recurring_scheduled_message, :cancelled, account: account, inbox: inbox, conversation: conversation, author: agent)

      post cancel_api_v1_account_conversation_recurring_scheduled_message_url(
        account_id: account.id, conversation_id: conversation.display_id, id: cancelled.id
      ), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'DELETE /recurring_scheduled_messages/:id' do
    it 'deletes the series and child occurrences and dispatches scheduled_message.deleted for children' do
      recurring = create(:recurring_scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)
      child = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation,
                                         author: agent, recurring_scheduled_message: recurring)
      allow(Rails.configuration.dispatcher).to receive(:dispatch)

      expect do
        delete api_v1_account_conversation_recurring_scheduled_message_url(
          account_id: account.id, conversation_id: conversation.display_id, id: recurring.id
        ), headers: agent.create_new_auth_token, as: :json
      end.to change(RecurringScheduledMessage, :count).by(-1)
                                                      .and change(ScheduledMessage, :count).by(-1)

      expect(response).to have_http_status(:no_content)
      expect(Rails.configuration.dispatcher).to have_received(:dispatch).with(
        Events::Types::SCHEDULED_MESSAGE_DELETED,
        kind_of(Time),
        hash_including(scheduled_message_data: hash_including(id: child.id, conversation_id: conversation.display_id))
      )
    end

    it 'rejects deleting a series while a child occurrence is processing' do
      recurring = create(:recurring_scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent)
      create(:scheduled_message, :processing, account: account, inbox: inbox, conversation: conversation,
                                              author: agent, recurring_scheduled_message: recurring)

      delete api_v1_account_conversation_recurring_scheduled_message_url(
        account_id: account.id, conversation_id: conversation.display_id, id: recurring.id
      ), headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
