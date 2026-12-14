require 'rails_helper'

RSpec.describe Psr::Ai::ConnectionTester do
  let(:account) { create(:account) }
  let(:tester) { described_class.new(account) }
  let(:public_ip) { IPAddr.new('93.184.216.34') }
  let(:provider_id) { SecureRandom.uuid }
  let(:mock_client) { instance_double(Psr::Ai::Client) }

  before do
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
  end

  it 'tests an unsaved provider and returns latency and model on success' do
    allow(Psr::Ai::Client).to receive(:new).and_return(mock_client)
    allow(mock_client).to receive(:chat).and_return({ content: 'OK', model: 'gpt-6-luna' })

    result = tester.call(
      name: 'OpenAI',
      provider_type: 'openai',
      base_url: 'https://api.openai.com/v1',
      default_model: 'gpt-6-luna',
      api_key: 'sk-test-key'
    )

    expect(result).to include('ok' => true, 'model' => 'gpt-6-luna', 'provider_type' => 'openai')
    expect(result['latency_ms']).to be_a(Integer)
  end

  it 'reuses saved API key when testing an existing provider on the same origin' do
    Psr::Ai::Settings.new(account).save(
      providers: [
        {
          id: provider_id,
          name: 'Saved OpenAI',
          provider_type: 'openai',
          base_url: 'https://api.openai.com/v1',
          default_model: 'gpt-6-luna',
          api_key: 'sk-saved-secret',
          enabled: true
        }
      ]
    )

    allow(Psr::Ai::Client).to receive(:new) do |args|
      expect(args[:providers].first.api_key).to eq('sk-saved-secret')
      mock_client
    end
    allow(mock_client).to receive(:chat).and_return({ content: 'OK', model: 'gpt-6-luna' })

    result = tester.call(
      id: provider_id,
      name: 'Saved OpenAI',
      provider_type: 'openai',
      base_url: 'https://api.openai.com/v1',
      default_model: 'gpt-6-luna',
      api_key: ''
    )

    expect(result['ok']).to be(true)
  end

  it 'refuses to reuse saved API key if the host changed during connection test' do
    Psr::Ai::Settings.new(account).save(
      providers: [
        {
          id: provider_id,
          name: 'Saved OpenAI',
          provider_type: 'openai',
          base_url: 'https://api.openai.com/v1',
          default_model: 'gpt-6-luna',
          api_key: 'sk-saved-secret',
          enabled: true
        }
      ]
    )

    result = tester.call(
      id: provider_id,
      provider_type: 'openai_compatible',
      base_url: 'https://attacker.example.com/v1',
      default_model: 'gpt-6-luna',
      api_key: ''
    )

    expect(result['ok']).to be(false)
    expect(result['error']).to match(/API key is required/)
  end

  it 'returns translated validation errors when required fields are missing' do
    I18n.with_locale(:pt_BR) do
      result = tester.call(
        provider_type: 'openai',
        base_url: 'https://api.openai.com/v1',
        default_model: '',
        api_key: 'sk-test'
      )

      expect(result['ok']).to be(false)
      expect(result['error']).to eq(I18n.t('psr_ai.errors.field_required', field: I18n.t('psr_ai.fields.default_model')))
    end
  end

  it 'forwards valid reasoning_effort and rejects unsupported values during connection test' do
    captured_provider = nil
    allow(Psr::Ai::Client).to receive(:new) do |args|
      captured_provider = args[:providers].first
      mock_client
    end
    allow(mock_client).to receive(:chat).and_return({ content: 'OK', model: 'gpt-6-luna' })

    result = tester.call(
      provider_type: 'openai_compatible',
      base_url: 'https://gateway.example.com/v1',
      default_model: 'gpt-6-luna',
      reasoning_effort: 'none',
      api_key: 'sk-test'
    )

    expect(result).to include('ok' => true, 'reasoning_effort' => 'none')
    expect(captured_provider.reasoning_effort).to eq('none')

    invalid = tester.call(
      provider_type: 'openai',
      base_url: 'https://api.openai.com/v1',
      default_model: 'gpt-6-luna',
      reasoning_effort: 'extreme',
      api_key: 'sk-test'
    )
    expect(invalid['ok']).to be(false)
    expect(invalid['error']).to include('extreme')
  end
end
