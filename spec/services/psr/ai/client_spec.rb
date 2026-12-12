require 'rails_helper'

RSpec.describe Psr::Ai::Client do
  let(:account) { create(:account) }
  let(:public_ip) { IPAddr.new('93.184.216.34') }
  let(:primary_provider) do
    Psr::Ai::ProviderConfig.new(
      id: SecureRandom.uuid,
      name: 'OpenRouter',
      provider_type: 'openai_compatible',
      base_url: 'https://openrouter.ai/api/v1',
      api_key: 'sk-secret-primary-token',
      model: 'openai/gpt-6-luna',
      enabled: true
    )
  end
  let(:fallback_provider) do
    Psr::Ai::ProviderConfig.new(
      id: SecureRandom.uuid,
      name: 'Gemini',
      provider_type: 'gemini',
      base_url: 'https://generativelanguage.googleapis.com/v1beta',
      api_key: 'gm-secret-fallback-token',
      model: 'gemini-2.5-flash',
      enabled: true
    )
  end
  let(:mock_chat) { instance_double(RubyLLM::Chat) }
  let(:mock_context) { instance_double(RubyLLM::Context, chat: mock_chat) }
  let(:mock_response) do
    instance_double(
      RubyLLM::Message,
      content: 'Resposta gerada',
      parsed: { 'data_de_chegada' => '2026-12-24' },
      tokens: RubyLLM::Tokens.new(input: 42, output: 18)
    )
  end

  before do
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
    allow(Llm::Config).to receive(:initialize!)
    allow(mock_chat).to receive(:with_instructions).and_return(mock_chat)
    allow(mock_chat).to receive(:with_temperature).and_return(mock_chat)
    allow(mock_chat).to receive(:with_schema).and_return(mock_chat)
    allow(mock_chat).to receive(:with_tools).and_return(mock_chat)
    allow(mock_chat).to receive(:add_message).and_return(mock_chat)
    allow(mock_chat).to receive(:ask).and_return(mock_response)
  end

  describe '#chat' do
    it 'raises NotConfiguredError when no provider is configured' do
      client = described_class.new(account: account, feature: 'composer', providers: [])

      expect { client.chat(messages: [{ role: 'user', content: 'Oi' }]) }.to raise_error(described_class::NotConfiguredError)
    end

    it 'configures an isolated RubyLLM context with custom URL, schema, tools, and history' do
      captured_config = RubyLLM::Configuration.new
      schema = Class.new
      tool = instance_double(RubyLLM::Tool)

      allow(RubyLLM).to receive(:context) do |&block|
        block.call(captured_config)
        mock_context
      end

      client = described_class.new(account: account, feature: 'travel_dates', providers: [primary_provider])
      result = client.chat(
        system: 'Extract dates',
        schema: schema,
        tools: [tool],
        temperature: 0.2,
        messages: [
          { role: 'user', content: 'Oi' },
          { role: 'assistant', content: 'Olá!' },
          { role: 'user', content: 'Chego dia 24/12' }
        ]
      )

      expect(captured_config.openai_api_key).to eq('sk-secret-primary-token')
      expect(captured_config.openai_api_base).to eq('https://openrouter.ai/api/v1')
      expect(captured_config.max_retries).to eq(0)
      expect(mock_context).to have_received(:chat).with(model: 'openai/gpt-6-luna', provider: :openai, assume_model_exists: true)
      expect(mock_chat).to have_received(:with_schema).with(schema)
      expect(mock_chat).to have_received(:with_tools).with(tool)
      expect(result).to include(content: { 'data_de_chegada' => '2026-12-24' }, provider_id: primary_provider.id, model: 'openai/gpt-6-luna')
    end

    it 'falls back to response.content when response.parsed is nil with a schema' do
      unparsed_response = instance_double(
        RubyLLM::Message,
        content: '{"data_de_chegada":"2026-12-24"}',
        parsed: nil,
        tokens: RubyLLM::Tokens.new(input: 10, output: 12)
      )
      allow(RubyLLM).to receive(:context).and_return(mock_context)
      allow(mock_chat).to receive(:ask).and_return(unparsed_response)

      client = described_class.new(account: account, feature: 'travel_dates', providers: [primary_provider])
      result = client.chat(schema: Class.new, messages: [{ role: 'user', content: 'Chego 24/12' }])

      expect(result[:content]).to eq('{"data_de_chegada":"2026-12-24"}')
      expect(result[:raw_content]).to eq('{"data_de_chegada":"2026-12-24"}')
    end

    it 'retries openai_compatible provider without strict schema when response_format is rejected' do
      schema = Class.new(Schematist::Schema) do
        string :data_de_chegada
      end
      first_chat = instance_double(RubyLLM::Chat)
      second_chat = instance_double(RubyLLM::Chat)
      degraded_response = instance_double(
        RubyLLM::Message,
        content: '{"data_de_chegada":"2026-12-24"}',
        parsed: nil,
        tokens: RubyLLM::Tokens.new(input: 20, output: 15)
      )
      [first_chat, second_chat].each do |chat|
        allow(chat).to receive(:with_instructions).and_return(chat)
        allow(chat).to receive(:with_temperature).and_return(chat)
        allow(chat).to receive(:with_schema).and_return(chat)
      end
      allow(first_chat).to receive(:ask).and_raise(StandardError, '400 Bad Request: response_format json_schema not supported')
      allow(second_chat).to receive(:ask).and_return(degraded_response)
      allow(mock_context).to receive(:chat).and_return(first_chat, second_chat)
      allow(RubyLLM).to receive(:context).and_return(mock_context)

      client = described_class.new(account: account, feature: 'travel_dates', providers: [primary_provider, fallback_provider])
      result = client.chat(system: 'Extract dates', schema: schema, messages: [{ role: 'user', content: 'Chego 24/12' }])

      expect(result[:provider_id]).to eq(primary_provider.id)
      expect(result[:content]).to eq('{"data_de_chegada":"2026-12-24"}')
      expect(first_chat).to have_received(:with_schema).with(schema)
      expect(second_chat).not_to have_received(:with_schema)
      expect(second_chat).to have_received(:with_instructions).with(a_string_including('Extract dates', 'data_de_chegada'))
    end

    it 'passes temperature 0.0 and omits with_temperature when temperature is nil' do
      allow(RubyLLM).to receive(:context).and_return(mock_context)
      client = described_class.new(account: account, feature: 'composer', providers: [primary_provider])

      client.chat(messages: [{ role: 'user', content: 'Oi' }], temperature: nil)
      expect(mock_chat).not_to have_received(:with_temperature)

      client.chat(messages: [{ role: 'user', content: 'Oi' }], temperature: 0.0)
      expect(mock_chat).to have_received(:with_temperature).with(0.0)
    end

    it 'falls back to the secondary provider when the primary fails' do
      configs = []
      failing_chat = instance_double(RubyLLM::Chat)
      failing_context = instance_double(RubyLLM::Context, chat: failing_chat)
      allow(failing_chat).to receive(:ask).and_raise(StandardError, 'Timeout with key sk-secret-primary-token')

      allow(RubyLLM).to receive(:context) do |&block|
        cfg = RubyLLM::Configuration.new
        block.call(cfg)
        configs << cfg
        configs.size == 1 ? failing_context : mock_context
      end

      client = described_class.new(account: account, feature: 'composer', providers: [primary_provider, fallback_provider])
      result = client.chat(messages: [{ role: 'user', content: 'Resuma' }])

      expect(result[:provider_id]).to eq(fallback_provider.id)
      expect(result[:content]).to eq('Resposta gerada')
      expect(configs.last.gemini_api_key).to eq('gm-secret-fallback-token')
    end

    it 'scrubs API keys from raised RequestError messages when all providers fail' do
      allow(RubyLLM).to receive(:context).and_return(mock_context)
      allow(mock_chat).to receive(:ask).and_raise(StandardError, 'Unauthorized token sk-secret-primary-token')

      client = described_class.new(account: account, feature: 'composer', providers: [primary_provider])
      raised_error = nil

      begin
        client.chat(messages: [{ role: 'user', content: 'Oi' }])
      rescue described_class::RequestError => e
        raised_error = e
      end

      expect(raised_error).to be_a(described_class::RequestError)
      expect(raised_error.message).to include('[REDACTED]')
      expect(raised_error.message).not_to include('sk-secret-primary-token')
    end
  end
end
