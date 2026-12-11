require 'rails_helper'

RSpec.describe Psr::Ai::Settings do
  let(:account) { create(:account) }
  let(:settings) { described_class.new(account) }
  let(:public_ip) { IPAddr.new('93.184.216.34') }
  let(:openai_id) { SecureRandom.uuid }
  let(:openrouter_id) { SecureRandom.uuid }

  before do
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
  end

  describe '#save and #public_settings' do
    it 'stores multiple encrypted providers and routes without exposing API keys' do
      result = settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI Principal',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1/',
            default_model: 'gpt-6-luna',
            api_key: 'sk-openai-secret',
            enabled: true
          },
          {
            id: openrouter_id,
            name: 'OpenRouter Backup',
            provider_type: 'openai_compatible',
            base_url: 'https://openrouter.ai/api/v1',
            default_model: 'google/gemini-2.5-flash',
            api_key: 'sk-or-secret',
            enabled: true
          }
        ],
        routing: {
          composer: {
            provider_id: openai_id,
            model: '',
            fallback_provider_id: openrouter_id,
            fallback_model: 'openai/gpt-5.2'
          }
        }
      )

      expect(result['providers'].size).to eq(2)
      expect(result['providers'].first).to include('id' => openai_id, 'base_url' => 'https://api.openai.com/v1', 'has_api_key' => true)
      expect(result.to_json).not_to include('sk-openai-secret')
      expect(result.to_json).not_to include('sk-or-secret')
      expect(account.reload.internal_attributes[described_class::KEY].to_json).not_to include('sk-openai-secret')
    end

    it 'preserves saved key when blank on the same origin' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-6-luna',
            api_key: 'sk-keep-me',
            enabled: true
          }
        ]
      )

      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI Renamed',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-5.2',
            api_key: '',
            enabled: true
          }
        ]
      )

      expect(settings.find_provider(openai_id).api_key).to eq('sk-keep-me')
      expect(settings.find_provider(openai_id).model).to eq('gpt-5.2')
    end

    it 'rejects blank key when changing the provider host' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-6-luna',
            api_key: 'sk-keep-me',
            enabled: true
          }
        ]
      )

      expect do
        settings.save(
          providers: [
            {
              id: openai_id,
              name: 'Redirected',
              provider_type: 'openai_compatible',
              base_url: 'https://other-host.example.com/v1',
              default_model: 'gpt-5.2',
              api_key: '',
              enabled: true
            }
          ]
        )
      end.to raise_error(described_class::ValidationError, /API key is required/)
    end

    it 'rejects unknown routed providers and identical primary/fallback providers' do
      expect do
        settings.save(
          providers: [],
          routing: { composer: { provider_id: openai_id } }
        )
      end.to raise_error(described_class::ValidationError, /does not exist/)

      expect do
        settings.save(
          providers: [
            {
              id: openai_id,
              name: 'OpenAI',
              provider_type: 'openai',
              base_url: 'https://api.openai.com/v1',
              default_model: 'gpt-6-luna',
              api_key: 'sk-123',
              enabled: true
            }
          ],
          routing: {
            composer: { provider_id: openai_id, fallback_provider_id: openai_id }
          }
        )
      end.to raise_error(described_class::ValidationError, /must differ/)
    end
  end

  describe '#resolve_for' do
    before do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'Primary',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-6-luna',
            api_key: 'sk-primary',
            enabled: true
          },
          {
            id: openrouter_id,
            name: 'Backup',
            provider_type: 'openai_compatible',
            base_url: 'https://openrouter.ai/api/v1',
            default_model: 'gemini-2.5-flash',
            api_key: 'sk-backup',
            enabled: true
          }
        ],
        routing: {
          composer: {
            provider_id: openai_id,
            model: 'gpt-5.2',
            fallback_provider_id: openrouter_id,
            fallback_model: ''
          }
        }
      )
    end

    it 'returns primary and fallback providers with model overrides applied' do
      resolved = settings.resolve_for('composer')

      expect(resolved.map(&:id)).to eq([openai_id, openrouter_id])
      expect(resolved.map(&:model)).to eq(['gpt-5.2', 'gemini-2.5-flash'])
      expect(settings.configured_for?('composer')).to be(true)
      expect(settings.configured_for?('copilot')).to be(false)
    end

    it 'skips disabled primary provider and falls back to enabled fallback' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'Primary',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-6-luna',
            api_key: '',
            enabled: false
          },
          {
            id: openrouter_id,
            name: 'Backup',
            provider_type: 'openai_compatible',
            base_url: 'https://openrouter.ai/api/v1',
            default_model: 'gemini-2.5-flash',
            api_key: '',
            enabled: true
          }
        ],
        routing: {
          composer: { provider_id: openai_id, fallback_provider_id: openrouter_id }
        }
      )

      resolved = settings.resolve_for('composer')
      expect(resolved.map(&:id)).to eq([openrouter_id])
    end

    it 'raises ArgumentError for unknown feature keys' do
      expect { settings.resolve_for('unknown_feature') }.to raise_error(ArgumentError)
    end
  end
end
