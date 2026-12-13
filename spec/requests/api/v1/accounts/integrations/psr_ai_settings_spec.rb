require 'rails_helper'

RSpec.describe 'PSR AI settings API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:path) { "/api/v1/accounts/#{account.id}/integrations/psr_ai_settings" }
  let(:public_ip) { IPAddr.new('93.184.216.34') }
  let(:provider_id) { SecureRandom.uuid }

  before do
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
  end

  describe 'authorization' do
    it 'forbids regular agents and API access token requests' do
      get path, headers: agent.create_new_auth_token
      expect(response).to have_http_status(:forbidden)

      get path, headers: { 'api_access_token' => admin.access_token.token }
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'GET /show and PATCH /update' do
    it 'allows administrators to manage multiple providers and routing without leaking keys' do
      get path, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['providers']).to eq([])
      expect(response.parsed_body['features']).to eq(%w[composer travel_dates copilot])

      patch path,
            headers: admin.create_new_auth_token,
            params: {
              providers: [
                {
                  id: provider_id,
                  name: 'OpenAI PSR',
                  provider_type: 'openai',
                  base_url: 'https://api.openai.com/v1',
                  default_model: 'gpt-6-luna',
                  api_key: 'sk-super-secret',
                  enabled: true
                }
              ],
              routing: {
                composer: { provider_id: provider_id, model: '' }
              }
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['providers'].first).to include('id' => provider_id, 'name' => 'OpenAI PSR', 'has_api_key' => true)
      expect(response.parsed_body['unreadable_provider_ids']).to eq([])
      expect(response.body).not_to include('sk-super-secret')
    end

    it 'exposes psr_ai feature flags on account show JSON via fast check' do
      Psr::Ai::Settings.new(account).save(
        providers: [
          {
            id: provider_id,
            name: 'OpenAI PSR',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-4.1-mini',
            api_key: 'sk-super-secret',
            enabled: true
          }
        ],
        routing: {
          composer: { provider_id: provider_id, model: '' },
          travel_dates: { provider_id: provider_id, model: '' },
          copilot: { provider_id: '' }
        }
      )

      get "/api/v1/accounts/#{account.id}", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'psr_ai_composer_enabled' => true,
        'psr_ai_travel_dates_enabled' => true,
        'psr_ai_copilot_enabled' => false
      )
    end

    it 'returns 422 when base URL fails SSRF or scheme validation' do
      patch path,
            headers: admin.create_new_auth_token,
            params: {
              providers: [
                {
                  id: provider_id,
                  name: 'Unsafe',
                  provider_type: 'openai_compatible',
                  base_url: 'http://169.254.169.254/latest',
                  default_model: 'gpt-6-luna',
                  api_key: 'sk-123',
                  enabled: true
                }
              ]
            },
            as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to be_present
    end

    it 'persists automation.auto_travel_dates_enabled and preserves it when omitted from PATCH' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil) do
        get path, headers: admin.create_new_auth_token
        expect(response.parsed_body['automation']).to eq('auto_travel_dates_enabled' => false)

        patch path,
              headers: admin.create_new_auth_token,
              params: { providers: [], routing: {}, automation: { auto_travel_dates_enabled: true } },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq('auto_travel_dates_enabled' => true)

        patch path,
              headers: admin.create_new_auth_token,
              params: { providers: [], routing: {} },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq('auto_travel_dates_enabled' => true)
      end
    end

    it 'persists explicit false automation setting even when ENV fallback is true' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true') do
        patch path,
              headers: admin.create_new_auth_token,
              params: { providers: [], routing: {}, automation: { auto_travel_dates_enabled: false } },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq('auto_travel_dates_enabled' => false)
      end
    end
  end

  describe 'POST /test_connection' do
    it 'tests provider credentials and returns latency on success' do
      tester = instance_double(Psr::Ai::ConnectionTester)
      allow(Psr::Ai::ConnectionTester).to receive(:new).with(account).and_return(tester)
      allow(tester).to receive(:call).and_return({ 'ok' => true, 'latency_ms' => 240, 'model' => 'gpt-6-luna', 'provider_type' => 'openai' })

      post "#{path}/test_connection",
           headers: admin.create_new_auth_token,
           params: {
             provider_type: 'openai',
             base_url: 'https://api.openai.com/v1',
             default_model: 'gpt-6-luna',
             api_key: 'sk-test'
           },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('ok' => true, 'latency_ms' => 240)
    end
  end
end
