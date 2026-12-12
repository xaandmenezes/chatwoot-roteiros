require 'rails_helper'

RSpec.describe 'Conversation PSR Copilot API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:contact) { create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2026-12-24T12:00:00.000Z' }) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let(:base_path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/psr_copilot" }
  let(:public_ip) { IPAddr.new('93.184.216.34') }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
  end

  after do
    Redis::Alfred.delete(Psr::Copilot::ThreadStore.new(account: account, conversation: conversation, user: agent).storage_key)
    Redis::Alfred.delete(Psr::Copilot::ThreadStore.new(account: account, conversation: conversation, user: other_agent).storage_key)
  end

  def configure_copilot_provider!
    provider_id = SecureRandom.uuid
    Psr::Ai::Settings.new(account).save(
      providers: [
        {
          id: provider_id,
          name: 'OpenRouter PSR',
          provider_type: 'openai_compatible',
          base_url: 'https://openrouter.ai/api/v1',
          default_model: 'openai/gpt-6-luna',
          api_key: 'sk-psr-copilot-secret',
          enabled: true
        }
      ],
      routing: { copilot: { provider_id: provider_id, model: '' } }
    )
  end

  describe 'authorization and account feature exposure' do
    it 'forbids API access token requests and agents without conversation access' do
      get base_path, headers: { 'api_access_token' => agent.access_token.token }
      expect(response).to have_http_status(:forbidden)

      get base_path, headers: other_agent.create_new_auth_token
      expect(response).to have_http_status(:unauthorized).or have_http_status(:forbidden)
    end

    it 'exposes psr_ai_copilot_enabled on account show JSON when copilot provider is configured' do
      get "/api/v1/accounts/#{account.id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['psr_ai_copilot_enabled']).to be(false)

      configure_copilot_provider!

      get "/api/v1/accounts/#{account.id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['psr_ai_copilot_enabled']).to be(true)
    end
  end

  describe 'GET /psr_copilot' do
    it 'returns state and threads on demand with zero LLM invocations' do
      configure_copilot_provider!
      expect(Psr::Ai::Client).not_to receive(:for)

      get base_path, headers: agent.create_new_auth_token

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'enabled' => true,
        'threads' => []
      )
      expect(response.parsed_body.dig('context_hints', 'contact_dates', 'data_de_chegada')).to eq('2026-12-24')
    end
  end

  describe 'POST /psr_copilot/messages and DELETE /psr_copilot/threads/:thread_id' do
    let(:mock_client) { instance_double(Psr::Ai::Client, configured?: true) }

    it 'creates and deletes an isolated Copilot thread for the current agent' do
      allow(Psr::Ai::Client).to receive(:for).with(account: account, feature: 'copilot').and_return(mock_client)
      allow(mock_client).to receive(:chat).and_return(
        content: {
          'answer' => 'Resumo pronto para o atendente.',
          'suggested_reply' => 'Olá! Posso enviar o roteiro de Trancoso?',
          'private_note_draft' => 'Interesse em Trancoso.'
        },
        provider_id: 'prov-1',
        provider_name: 'OpenRouter PSR',
        model: 'openai/gpt-6-luna'
      )

      post "#{base_path}/messages", params: { quick_action: 'summarize_interests' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)

      thread_id = response.parsed_body.dig('thread', 'id')
      expect(thread_id).to be_present
      expect(response.parsed_body.dig('user_message', 'content')).to eq(Psr::Copilot::ChatService::QUICK_ACTION_LABELS['summarize_interests'])
      expect(response.parsed_body.dig('assistant_message', 'actions', 'suggested_reply')).to eq('Olá! Posso enviar o roteiro de Trancoso?')

      create(:inbox_member, inbox: inbox, user: other_agent)
      delete "#{base_path}/threads/#{thread_id}", headers: other_agent.create_new_auth_token
      expect(response).to have_http_status(:not_found)

      delete "#{base_path}/threads/#{thread_id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['status']).to eq('deleted')
    end

    it 'returns 422 when not configured or blank and 502 on provider failure' do
      post "#{base_path}/messages", params: { message: '   ' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('invalid_message')

      post "#{base_path}/messages", params: { message: 'Resuma' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('not_configured')

      allow(Psr::Ai::Client).to receive(:for).with(account: account, feature: 'copilot').and_return(mock_client)
      allow(mock_client).to receive(:chat).and_raise(Psr::Ai::Client::RequestError, 'Upstream timeout')

      post "#{base_path}/messages", params: { message: 'Resuma' }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:bad_gateway)
      expect(response.parsed_body['error']).to eq('request_failed')
    end
  end

  describe 'POST /psr_copilot/private_note' do
    it 'creates a strictly private note authored by Current.user without ever sending customer messages' do
      post "#{base_path}/private_note",
           params: { content: 'Passagem de turno: cliente chega dia 24/12.' },
           headers: agent.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      created_message = conversation.messages.find(response.parsed_body.dig('message', 'id'))
      expect(created_message.private?).to be(true)
      expect(created_message.sender).to eq(agent)
      expect(created_message.content).to eq('Passagem de turno: cliente chega dia 24/12.')
    end

    it 'returns 422 when private note content is blank' do
      post "#{base_path}/private_note", params: { content: '  ' }, headers: agent.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('blank_content')
    end
  end
end
