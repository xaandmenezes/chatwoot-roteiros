require 'rails_helper'

RSpec.describe 'PSR Commercial Kanban & Funnel Stage API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:contact) { create(:contact, account: account, name: 'Ana Cliente', phone_number: '+5511999990000') }
  let!(:conversation) do
    create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent,
                          custom_attributes: { 'temperatura_lead' => 'quente' })
  end

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  after do
    Redis::Alfred.delete("PSR_TEMP_DEF:#{account.id}:v1")
  end

  describe 'AgentBot rejection' do
    it 'rejects AgentBot tokens on commercial kanban, stages, and conversation funnel_stage endpoints' do
      bot = create(:agent_bot, account: account)
      create(:agent_bot_inbox, inbox: inbox, agent_bot: bot)
      bot_headers = { api_access_token: bot.access_token.token }

      get "/api/v1/accounts/#{account.id}/psr/commercial_kanban", headers: bot_headers, as: :json
      expect(response.status).to be_in([401, 403])

      get "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages", headers: bot_headers, as: :json
      expect(response.status).to be_in([401, 403])

      patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/funnel_stage",
            params: { stage_id: nil },
            headers: bot_headers,
            as: :json
      expect(response.status).to be_in([401, 403])
    end
  end

  describe 'GET /api/v1/accounts/:account_id/psr/commercial_kanban' do
    it 'provisions default stages and returns cards scoped by PSR_RESTRICTED_INBOX_ID' do
      create(:message, conversation: conversation, account: account, inbox: inbox, message_type: :incoming, content: 'Quero cotação')
      create(:conversation, account: account, inbox: inbox, assignee: other_agent,
                            custom_attributes: { 'temperatura_lead' => 'morno' })

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get "/api/v1/accounts/#{account.id}/psr/commercial_kanban",
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:ok)
        expect(response.headers['Cache-Control']).to include('no-store')

        body = response.parsed_body
        expect(body['stages'].pluck('name')).to eq(['Novo Lead', 'Sondagem', 'Negociação', 'Venda / Aguardando Pagamento'])
        expect(body['conversations'].pluck('id')).to eq([conversation.display_id])
        expect(body['conversations'].first).to include(
          'id' => conversation.display_id,
          'temperatura_lead' => 'quente',
          'psr_funnel_stage_id' => nil,
          'contact' => a_hash_including('id' => contact.id, 'name' => 'Ana Cliente', 'phone_number' => '+5511999990000'),
          'assignee' => a_hash_including('id' => agent.id, 'name' => agent.name),
          'last_message' => a_hash_including('content' => 'Quero cotação')
        )
      end
    end

    it 'grants supervisor access and filters by temperature' do
      hidden_conv = create(:conversation, account: account, inbox: inbox, assignee: other_agent,
                                          custom_attributes: { 'temperatura_lead' => 'morno' })
      inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get "/api/v1/accounts/#{account.id}/psr/commercial_kanban",
            params: { temperature: 'morno' },
            headers: agent.create_new_auth_token,
            as: :json

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['conversations'].pluck('id')).to eq([hidden_conv.display_id])
      end
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/conversations/:conversation_id/funnel_stage' do
    it 'updates conversation stage, records manual transitions, and serializes psr_funnel_stage_id' do
      Psr::CommercialSetupService.ensure_default_funnel_stages!(account)
      stage = account.psr_funnel_stages.find_by!(slug: 'negociacao')

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/funnel_stage",
              params: { stage_id: stage.id },
              headers: agent.create_new_auth_token,
              as: :json

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body).to include(
          'id' => conversation.display_id,
          'psr_funnel_stage_id' => stage.id,
          'stage' => a_hash_including('id' => stage.id, 'slug' => 'negociacao')
        )
        expect(conversation.reload.psr_funnel_stage_id).to eq(stage.id)
        expect(conversation.psr_stage_transitions.active.sole.source).to eq('manual')

        get "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}",
            headers: agent.create_new_auth_token,
            as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['psr_funnel_stage_id']).to eq(stage.id)
        expect(Conversations::EventDataPresenter.new(conversation).push_data[:psr_funnel_stage_id]).to eq(stage.id)
      end
    end

    it 'enforces access, clears stage on nil, and rejects inactive or foreign stages' do
      Psr::CommercialSetupService.ensure_default_funnel_stages!(account)
      stage = account.psr_funnel_stages.find_by!(slug: 'negociacao')
      inactive = Psr::FunnelStage.create!(account: account, name: 'Inativa', active: false, position: 9)
      foreign_stage = Psr::FunnelStage.create!(account: other_account, name: 'Foreign', position: 0)
      hidden_conv = create(:conversation, account: account, inbox: inbox, assignee: other_agent)
      conversation.update!(psr_funnel_stage: stage)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        patch "/api/v1/accounts/#{account.id}/conversations/#{hidden_conv.display_id}/funnel_stage",
              params: { stage_id: stage.id }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unauthorized)

        patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/funnel_stage",
              params: { stage_id: nil }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:ok)
        expect(conversation.reload.psr_funnel_stage_id).to be_nil

        patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/funnel_stage",
              params: { stage_id: inactive.id }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)

        patch "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/funnel_stage",
              params: { stage_id: foreign_stage.id }, headers: agent.create_new_auth_token, as: :json
        expect(response).to have_http_status(:not_found)
      end
    end
  end

  describe 'Custom stages CRUD & reorder (/psr/commercial_kanban/stages)' do
    it 'allows dashboard agents to list and create custom stages while keeping /psr/funnel_stages admin-only' do
      get "/api/v1/accounts/#{account.id}/psr/funnel_stages", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)

      get "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].size).to eq(4)

      post "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages",
           params: { funnel_stage: { name: 'Follow-up VIP', role: 'other', color: '#EC4899' } },
           headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:created)
      expect(response.parsed_body['payload']).to include('name' => 'Follow-up VIP', 'slug' => 'follow-up-vip', 'position' => 4)

      post "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages",
           params: { funnel_stage: { name: 'Follow-up VIP' } },
           headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'allows dashboard agents to update and reorder custom stages' do
      Psr::CommercialSetupService.ensure_default_funnel_stages!(account)
      created_stage = account.psr_funnel_stages.create!(name: 'Follow-up VIP', role: 'other', color: '#EC4899', position: 4)

      patch "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages/#{created_stage.id}",
            params: { funnel_stage: { active: false, name: 'VIP Arquivado' } },
            headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('name' => 'VIP Arquivado', 'active' => false)

      ordered_ids = account.psr_funnel_stages.ordered.pluck(:id).reverse
      patch "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages/reorder",
            params: { ordered_ids: ordered_ids }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).to eq(ordered_ids)
    end

    it 'allows dashboard agents to delete custom stages and nullifies assigned conversations' do
      Psr::CommercialSetupService.ensure_default_funnel_stages!(account)
      created_stage = account.psr_funnel_stages.create!(name: 'Follow-up VIP', role: 'other', color: '#EC4899', position: 4)
      conversation.update!(psr_funnel_stage_id: created_stage.id)

      delete "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages/#{created_stage.id}",
             headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(Psr::FunnelStage.exists?(created_stage.id)).to be(false)
      expect(conversation.reload.psr_funnel_stage_id).to be_nil

      # Foreign-account stages cannot be modified or deleted
      foreign_stage = Psr::FunnelStage.create!(account: other_account, name: 'Foreign Stage', position: 0)
      patch "/api/v1/accounts/#{account.id}/psr/commercial_kanban/stages/#{foreign_stage.id}",
            params: { funnel_stage: { name: 'Hijacked' } },
            headers: agent.create_new_auth_token,
            as: :json
      expect(response).to have_http_status(:not_found)
    end
  end
end
