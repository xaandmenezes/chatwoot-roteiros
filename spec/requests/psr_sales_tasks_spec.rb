require 'rails_helper'

RSpec.describe 'PSR Sales Tasks API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, name: 'Carlos Viari', phone_number: '+5511988887777') }
  let(:foreign_contact) { create(:contact, account: other_account, name: 'Estrangeiro') }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let!(:other_conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: other_agent) }

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  describe 'AgentBot rejection' do
    it 'rejects AgentBot tokens on account and conversation sales task endpoints' do
      bot = create(:agent_bot, account: account)
      create(:agent_bot_inbox, inbox: inbox, agent_bot: bot)
      bot_headers = { api_access_token: bot.access_token.token }

      get "/api/v1/accounts/#{account.id}/psr/sales_tasks", headers: bot_headers, as: :json
      expect(response.status).to be_in([401, 403])

      get "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks",
          headers: bot_headers,
          as: :json
      expect(response.status).to be_in([401, 403])
    end
  end

  describe 'Account-wide /api/v1/accounts/:account_id/psr/sales_tasks' do
    it 'lists visible tasks with bucket counts and exact JSON contract' do
      account.update!(reporting_timezone: 'America/Sao_Paulo')
      overdue_task = Psr::SalesTask.create!(
        account: account, user: agent, created_by: agent, conversation: conversation,
        title: 'Cobrar sinal', description: 'Enviar Pix', due_at: 15.minutes.ago
      )
      upcoming_task = Psr::SalesTask.create!(
        account: account, user: agent, created_by: agent, contact: contact,
        title: 'Revisar roteiro', due_at: 2.days.from_now
      )
      Psr::SalesTask.create!(account: account, user: agent, conversation: other_conversation, title: 'Outro', due_at: 10.minutes.ago)
      Psr::SalesTask.create!(account: account, user: other_agent, conversation: other_conversation, title: 'Colega', due_at: 1.hour.from_now)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect do
          get "/api/v1/accounts/#{account.id}/psr/sales_tasks", headers: agent.create_new_auth_token, as: :json
        end.to change(Notification, :count).by(1)

        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body['payload'].pluck('id')).to eq([overdue_task.id, upcoming_task.id])
        expect(body['meta']['counts']).to eq('overdue' => 1, 'today' => 0, 'upcoming' => 1, 'completed' => 0)
        expect(body['payload'].first.keys).to match_array(
          %w[
            id account_id user_id created_by_id conversation_id conversation_display_id
            contact_id contact assignee title description due_at status bucket is_overdue
            completed_at notified_at created_at updated_at
          ]
        )
        expect(body['payload'].first).to include(
          'id' => overdue_task.id, 'conversation_id' => conversation.id, 'conversation_display_id' => conversation.display_id,
          'contact_id' => contact.id, 'bucket' => 'overdue', 'is_overdue' => true, 'status' => 'pending',
          'contact' => a_hash_including('id' => contact.id, 'name' => 'Carlos Viari', 'phone_number' => '+5511988887777'),
          'assignee' => a_hash_including('id' => agent.id, 'name' => agent.name)
        )
      end
    end

    it 'dispatches due notifications idempotently and filters by bucket' do
      overdue_task = Psr::SalesTask.create!(
        account: account, user: agent, created_by: agent, conversation: conversation,
        title: 'Cobrar sinal', due_at: 15.minutes.ago
      )
      Psr::SalesTask.create!(
        account: account, user: agent, created_by: agent, contact: contact,
        title: 'Revisar roteiro', due_at: 2.days.from_now
      )

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get "/api/v1/accounts/#{account.id}/psr/sales_tasks", headers: agent.create_new_auth_token, as: :json
        expect do
          get "/api/v1/accounts/#{account.id}/psr/sales_tasks", headers: agent.create_new_auth_token, as: :json
        end.not_to change(Notification, :count)

        get "/api/v1/accounts/#{account.id}/psr/sales_tasks",
            params: { bucket: 'overdue' }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['payload'].pluck('id')).to eq([overdue_task.id])
      end
    end

    it 'returns 422 on invalid task payload and 404 on foreign-account task mutations' do
      post "/api/v1/accounts/#{account.id}/psr/sales_tasks",
           params: { sales_task: { title: '', due_at: 1.hour.from_now.iso8601, contact_id: contact.id } },
           headers: agent.create_new_auth_token,
           as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      foreign_task = Psr::SalesTask.create!(
        account: other_account,
        user: create(:user, account: other_account, role: :agent),
        contact: foreign_contact,
        title: 'Outra conta',
        due_at: 1.hour.from_now
      )
      post "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{foreign_task.id}/complete",
           headers: admin.create_new_auth_token,
           as: :json
      expect(response).to have_http_status(:not_found)
    end

    it 'scopes contact_id and conversation_id, locks user_id for non-admins, and allows admin delegation' do
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        post "/api/v1/accounts/#{account.id}/psr/sales_tasks",
             params: {
               sales_task: {
                 title: 'Follow-up proposta', due_at: 2.hours.from_now.iso8601,
                 conversation_id: conversation.display_id, user_id: other_agent.id
               }
             },
             headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:created)
        expect(response.parsed_body['payload']['user_id']).to eq(agent.id)

        post "/api/v1/accounts/#{account.id}/psr/sales_tasks",
             params: { sales_task: { title: 'Cross', due_at: 1.hour.from_now.iso8601, contact_id: foreign_contact.id } },
             headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:not_found)

        post "/api/v1/accounts/#{account.id}/psr/sales_tasks",
             params: { sales_task: { title: 'Bloqueada', due_at: 1.hour.from_now.iso8601, conversation_id: other_conversation.display_id } },
             headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unauthorized)

        post "/api/v1/accounts/#{account.id}/psr/sales_tasks",
             params: {
               sales_task: {
                 title: 'Tarefa delegada', due_at: 2.hours.from_now.iso8601,
                 conversation_id: other_conversation.display_id, user_id: other_agent.id
               }
             },
             headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:created)
        expect(response.parsed_body['payload']['user_id']).to eq(other_agent.id)
      end
    end

    it 'enforces ownership and supports complete, reopen, update, and destroy' do
      task = Psr::SalesTask.create!(
        account: account, user: agent, conversation: conversation, title: 'Follow-up proposta', due_at: 2.hours.from_now
      )

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        post "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}/complete",
             headers: other_agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unauthorized)

        post "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}/complete",
             headers: agent.create_new_auth_token, as: :json
        expect(response.parsed_body['payload']).to include('status' => 'completed', 'bucket' => 'completed')

        post "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}/reopen",
             headers: agent.create_new_auth_token, as: :json
        expect(response.parsed_body['payload']).to include('status' => 'pending', 'completed_at' => nil)

        patch "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}",
              params: { sales_task: { title: 'Follow-up atualizado' } }, headers: agent.create_new_auth_token, as: :json
        expect(response.parsed_body['payload']['title']).to eq('Follow-up atualizado')

        patch "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}",
              params: { sales_task: { status: 'invalid_status' } }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)

        delete "/api/v1/accounts/#{account.id}/psr/sales_tasks/#{task.id}",
               headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:no_content)
        expect(Psr::SalesTask.exists?(task.id)).to be(false)
      end
    end
  end

  describe 'Conversation-scoped /api/v1/accounts/:account_id/conversations/:conversation_id/sales_tasks' do
    it 'enforces portfolio visibility and supports individual vs admin scope=all' do
      own_task = Psr::SalesTask.create!(account: account, user: agent, conversation: conversation, title: 'Minha tarefa', due_at: 1.hour.from_now)
      admin_task = Psr::SalesTask.create!(account: account, user: admin, conversation: conversation, title: 'Tarefa admin', due_at: 2.hours.from_now)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get "/api/v1/accounts/#{account.id}/conversations/#{other_conversation.display_id}/sales_tasks",
            headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unauthorized)

        get "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks",
            headers: agent.create_new_auth_token, as: :json
        expect(response.parsed_body['payload'].pluck('id')).to eq([own_task.id])

        get "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks",
            params: { scope: 'all' }, headers: agent.create_new_auth_token, as: :json
        expect(response.parsed_body['payload'].pluck('id')).to eq([own_task.id])

        get "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks",
            params: { scope: 'all' }, headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['payload'].pluck('id')).to contain_exactly(own_task.id, admin_task.id)
      end
    end

    it 'creates, completes, validates, and destroys conversation-scoped sales tasks' do
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks",
             params: { sales_task: { title: 'Confirmar hotel', due_at: 3.hours.from_now.iso8601 } },
             headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:created)
        created_id = response.parsed_body['payload']['id']

        post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks/#{created_id}/complete",
             headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['payload']['status']).to eq('completed')

        patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks/#{created_id}",
              params: { sales_task: { status: 'invalid_status' } },
              headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)

        delete "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/sales_tasks/#{created_id}",
               headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:no_content)
      end
    end
  end
end
