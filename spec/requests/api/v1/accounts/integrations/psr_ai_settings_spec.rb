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
      expect(response.parsed_body['features']).to eq(%w[composer travel_dates copilot recap])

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

    it 'exposes reasoning_efforts and persists provider and routing reasoning_effort' do
      get path, headers: admin.create_new_auth_token
      expect(response.parsed_body['reasoning_efforts']).to eq(Psr::Ai::ProviderConfig::REASONING_EFFORTS)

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
                  reasoning_effort: 'none',
                  api_key: 'sk-super-secret',
                  enabled: true
                }
              ],
              routing: {
                composer: { provider_id: provider_id, model: '', reasoning_effort: 'low' }
              }
            },
            as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['providers'].first['reasoning_effort']).to eq('none')
      expect(response.parsed_body['routing']['composer']).to include('reasoning_effort' => 'low', 'fallback_reasoning_effort' => '')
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
          copilot: { provider_id: '' },
          recap: { provider_id: provider_id, model: '' }
        },
        automation: {
          auto_recap_enabled: true
        }
      )

      get "/api/v1/accounts/#{account.id}", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include(
        'psr_ai_composer_enabled' => true,
        'psr_ai_travel_dates_enabled' => true,
        'psr_ai_copilot_enabled' => false,
        'psr_ai_recap_enabled' => true,
        'psr_ai_auto_recap_enabled' => true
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

    it 'persists automation settings and preserves omitted keys across PATCH requests' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil, PSR_AI_AUTO_RECAP_ENABLED: nil) do
        get path, headers: admin.create_new_auth_token
        expect(response.parsed_body['automation']).to eq(
          'auto_travel_dates_enabled' => false,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 150
        )

        patch path,
              headers: admin.create_new_auth_token,
              params: {
                providers: [],
                routing: {},
                automation: { auto_travel_dates_enabled: true, auto_recap_enabled: true, recap_daily_account_limit: 250 }
              },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq(
          'auto_travel_dates_enabled' => true,
          'auto_recap_enabled' => true,
          'recap_daily_account_limit' => 250
        )

        patch path,
              headers: admin.create_new_auth_token,
              params: { providers: [], routing: {} },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq(
          'auto_travel_dates_enabled' => true,
          'auto_recap_enabled' => true,
          'recap_daily_account_limit' => 250
        )
      end
    end

    it 'persists explicit false automation settings even when ENV fallbacks are true' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true', PSR_AI_AUTO_RECAP_ENABLED: 'true') do
        patch path,
              headers: admin.create_new_auth_token,
              params: {
                providers: [],
                routing: {},
                automation: { auto_travel_dates_enabled: false, auto_recap_enabled: false }
              },
              as: :json
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['automation']).to eq(
          'auto_travel_dates_enabled' => false,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 150
        )
      end
    end

    it 'returns 422 when recap_daily_account_limit is outside 1..5000' do
      patch path,
            headers: admin.create_new_auth_token,
            params: { providers: [], routing: {}, automation: { recap_daily_account_limit: 5001 } },
            as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to be_present
    end

    it 'returns 422 when reasoning_effort is unsupported' do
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
                  reasoning_effort: 'ultra',
                  api_key: 'sk-test',
                  enabled: true
                }
              ]
            },
            as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to include('ultra')
    end
  end

  describe 'POST /test_connection' do
    it 'tests provider credentials with reasoning_effort and returns latency on success' do
      tester = instance_double(Psr::Ai::ConnectionTester)
      allow(Psr::Ai::ConnectionTester).to receive(:new).with(account).and_return(tester)
      allow(tester).to receive(:call).and_return({ 'ok' => true, 'latency_ms' => 240, 'model' => 'gpt-6-luna', 'provider_type' => 'openai' })

      post "#{path}/test_connection",
           headers: admin.create_new_auth_token,
           params: {
             provider_type: 'openai',
             base_url: 'https://api.openai.com/v1',
             default_model: 'gpt-6-luna',
             reasoning_effort: 'none',
             api_key: 'sk-test'
           },
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('ok' => true, 'latency_ms' => 240)
      expect(tester).to have_received(:call).with(hash_including('reasoning_effort' => 'none'))
    end
  end
end
