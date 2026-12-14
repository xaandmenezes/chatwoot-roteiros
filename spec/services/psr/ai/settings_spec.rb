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

    it 'rejects unknown routed providers and identical primary/fallback provider and model' do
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
              default_model: 'gpt-4.1-mini',
              api_key: 'sk-123',
              enabled: true
            }
          ],
          routing: {
            composer: { provider_id: openai_id, fallback_provider_id: openai_id, fallback_model: 'gpt-4.1-mini' }
          }
        )
      end.to raise_error(described_class::ValidationError, /must differ/)
    end

    it 'allows fallback on the same provider when effective fallback model differs from primary' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-4.1-mini',
            api_key: 'sk-123',
            enabled: true
          }
        ],
        routing: {
          composer: {
            provider_id: openai_id,
            model: 'gpt-5.2',
            fallback_provider_id: openai_id,
            fallback_model: ''
          }
        }
      )

      resolved = settings.resolve_for('composer')
      expect(resolved.map(&:id)).to eq([openai_id, openai_id])
      expect(resolved.map(&:model)).to eq(['gpt-5.2', 'gpt-4.1-mini'])
    end

    it 'reports unreadable_provider_ids in public_settings when decryption fails' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'OpenAI',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-4.1-mini',
            api_key: 'sk-123',
            enabled: true
          }
        ]
      )
      stored = account.reload.internal_attributes[described_class::KEY].deep_dup
      stored['providers'] << {
        'id' => openrouter_id,
        'name' => 'Corrupted',
        'provider_type' => 'openai_compatible',
        'base_url' => 'https://openrouter.ai/api/v1',
        'default_model' => 'google/gemini-2.5-flash',
        'enabled' => true,
        'encrypted_api_key' => 'not-a-valid-ciphertext'
      }
      account.update!(internal_attributes: account.internal_attributes.merge(described_class::KEY => stored))

      public_data = settings.public_settings
      expect(public_data['providers'].map { |item| item['id'] }).to eq([openai_id])
      expect(public_data['unreadable_provider_ids']).to eq([openrouter_id])
    end

    it 'translates validation errors in pt_BR' do
      I18n.with_locale(:pt_BR) do
        expect do
          settings.save(providers: [], routing: { composer: { provider_id: openai_id } })
        end.to raise_error(described_class::ValidationError, I18n.t('psr_ai.errors.referenced_provider_not_found'))
      end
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

    it 'inherits provider reasoning_effort and applies per-route primary and fallback overrides' do
      saved = settings.save(
        providers: [
          {
            id: openai_id,
            name: 'Primary',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-6-luna',
            reasoning_effort: 'none',
            api_key: '',
            enabled: true
          },
          {
            id: openrouter_id,
            name: 'Backup',
            provider_type: 'openai_compatible',
            base_url: 'https://openrouter.ai/api/v1',
            default_model: 'gemini-2.5-flash',
            reasoning_effort: 'low',
            api_key: '',
            enabled: true
          }
        ],
        routing: {
          recap: {
            provider_id: openai_id,
            model: '',
            reasoning_effort: '',
            fallback_provider_id: openrouter_id,
            fallback_model: '',
            fallback_reasoning_effort: 'minimal'
          },
          copilot: {
            provider_id: openai_id,
            model: '',
            reasoning_effort: 'high',
            fallback_provider_id: openrouter_id,
            fallback_model: '',
            fallback_reasoning_effort: ''
          }
        }
      )

      expect(saved['reasoning_efforts']).to eq(Psr::Ai::ProviderConfig::REASONING_EFFORTS)
      expect(saved['providers'].first['reasoning_effort']).to eq('none')
      expect(saved['routing']['recap']).to include('reasoning_effort' => '', 'fallback_reasoning_effort' => 'minimal')
      expect(saved['routing']['copilot']).to include('reasoning_effort' => 'high', 'fallback_reasoning_effort' => '')

      expect(settings.resolve_for('recap').map(&:reasoning_effort)).to eq(%w[none minimal])
      expect(settings.resolve_for('copilot').map(&:reasoning_effort)).to eq(%w[high low])
    end

    it 'rejects unsupported reasoning_effort values with localized error messages' do
      expect do
        settings.save(
          providers: [
            {
              id: openai_id,
              name: 'Primary',
              provider_type: 'openai',
              base_url: 'https://api.openai.com/v1',
              default_model: 'gpt-6-luna',
              reasoning_effort: 'turbo',
              api_key: '',
              enabled: true
            }
          ]
        )
      end.to raise_error(described_class::ValidationError, /Unsupported reasoning effort: turbo/)

      I18n.with_locale(:pt_BR) do
        expect do
          settings.save(
            providers: [
              {
                id: openai_id,
                name: 'Primary',
                provider_type: 'openai',
                base_url: 'https://api.openai.com/v1',
                default_model: 'gpt-6-luna',
                api_key: '',
                enabled: true
              }
            ],
            routing: {
              composer: { provider_id: openai_id, reasoning_effort: 'invalid' }
            }
          )
        end.to raise_error(described_class::ValidationError, I18n.t('psr_ai.errors.unsupported_reasoning_effort', effort: 'invalid'))
      end
    end
  end

  describe '#feature_configured_fast?' do
    it 'checks feature readiness without decrypting credentials' do
      settings.save(
        providers: [
          {
            id: openai_id,
            name: 'Primary',
            provider_type: 'openai',
            base_url: 'https://api.openai.com/v1',
            default_model: 'gpt-4.1-mini',
            api_key: 'sk-primary',
            enabled: true
          }
        ],
        routing: {
          composer: { provider_id: openai_id },
          travel_dates: { provider_id: '' }
        }
      )

      encryptor = instance_double(Psr::Ai::CredentialEncryptor)
      allow(Psr::Ai::CredentialEncryptor).to receive(:new).with(account).and_return(encryptor)
      allow(encryptor).to receive(:decrypt)
      fresh_settings = described_class.new(account.reload)

      expect(fresh_settings.feature_configured_fast?('composer')).to be(true)
      expect(fresh_settings.feature_configured_fast?('travel_dates')).to be(false)
      expect(fresh_settings.feature_configured_fast?('copilot')).to be(false)
      expect(encryptor).not_to have_received(:decrypt)
    end
  end

  describe '#auto_travel_dates_enabled? and automation persistence' do
    it 'falls back to ENV defaults when automation keys are absent' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil, PSR_AI_AUTO_RECAP_ENABLED: nil) do
        expect(settings.auto_travel_dates_enabled?).to be(false)
        expect(settings.auto_recap_enabled?).to be(false)
        expect(settings.recap_daily_account_limit).to eq(150)
        expect(settings.public_settings['automation']).to eq(
          'auto_travel_dates_enabled' => false,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 150
        )
      end
    end

    it 'respects explicit stored false over ENV true fallbacks' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: 'true', PSR_AI_AUTO_RECAP_ENABLED: 'true') do
        expect(settings.auto_travel_dates_enabled?).to be(true)
        expect(settings.auto_recap_enabled?).to be(true)

        saved = settings.save(
          providers: [],
          routing: {},
          automation: { auto_travel_dates_enabled: false, auto_recap_enabled: false }
        )
        expect(saved['automation']).to eq(
          'auto_travel_dates_enabled' => false,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 150
        )
        expect(settings.auto_travel_dates_enabled?).to be(false)
        expect(settings.auto_recap_enabled?).to be(false)
      end
    end

    it 'persists explicit automation values and preserves omitted automation keys across saves' do
      with_modified_env(PSR_AI_AUTO_TRAVEL_DATES_ENABLED: nil, PSR_AI_AUTO_RECAP_ENABLED: nil) do
        saved = settings.save(
          providers: [],
          routing: {},
          automation: { auto_travel_dates_enabled: true, auto_recap_enabled: true, recap_daily_account_limit: 300 }
        )
        expect(saved['automation']).to eq(
          'auto_travel_dates_enabled' => true,
          'auto_recap_enabled' => true,
          'recap_daily_account_limit' => 300
        )

        partial_saved = settings.save(providers: [], routing: {}, automation: { auto_recap_enabled: false })
        expect(partial_saved['automation']).to eq(
          'auto_travel_dates_enabled' => true,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 300
        )

        legacy_saved = settings.save(providers: [], routing: {})
        expect(legacy_saved['automation']).to eq(
          'auto_travel_dates_enabled' => true,
          'auto_recap_enabled' => false,
          'recap_daily_account_limit' => 300
        )
      end
    end

    it 'validates recap_daily_account_limit bounds with localized error messages' do
      [0, -1, 5001, 'abc', '', 12.5, nil].each do |invalid_limit|
        expect do
          settings.save(providers: [], routing: {}, automation: { recap_daily_account_limit: invalid_limit })
        end.to raise_error(described_class::ValidationError, /between 1 and 5000/)
      end

      I18n.with_locale(:pt_BR) do
        expect do
          settings.save(providers: [], routing: {}, automation: { recap_daily_account_limit: 9999 })
        end.to raise_error(described_class::ValidationError, /entre 1 e 5000/)
      end
    end
  end
end
