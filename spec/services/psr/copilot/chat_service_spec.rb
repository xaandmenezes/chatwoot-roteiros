require 'rails_helper'

RSpec.describe Psr::Copilot::ChatService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2026-12-20T12:00:00.000Z' }) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let(:mock_client) { instance_double(Psr::Ai::Client, configured?: true) }
  let(:thread_store) { Psr::Copilot::ThreadStore.new(account: account, conversation: conversation, user: agent) }
  let(:context_builder) do
    instance_double(
      Psr::Copilot::ContextBuilder,
      build: {
        text: 'Histórico da conversa: [Voice Message] Chegamos dia 24/12 e voltamos dia 31/12.',
        sources: { message_count: 2, audio_transcripts: 1, viari_linked: false, travel_dates_present: true }
      }
    )
  end

  after do
    Redis::Alfred.delete(thread_store.storage_key)
  end

  it 'raises NotConfiguredError when no copilot provider is configured' do
    unconfigured = instance_double(Psr::Ai::Client, configured?: false)
    service = described_class.new(conversation: conversation, user: agent, client: unconfigured, context_builder: context_builder)

    expect { service.call(message: 'Resuma a conversa') }.to raise_error(Psr::Ai::Client::NotConfiguredError)
  end

  it 'raises ArgumentError when message and quick_action are blank' do
    service = described_class.new(conversation: conversation, user: agent, client: mock_client, context_builder: context_builder)

    expect { service.call(message: '   ') }.to raise_error(ArgumentError, /blank/)
  end

  it 'invokes Psr::Ai::Client with PSR prompt, normalizes actions with date conflict check, and persists thread history' do
    captured = []
    allow(mock_client).to receive(:chat) do |**kwargs|
      captured << kwargs
      {
        content: {
          'answer' => 'O cliente mencionou viagem de **24/12 a 31/12**.',
          'suggested_reply' => 'Olá! Confirmo o período de 24/12 a 31/12 para montarmos seu roteiro.',
          'private_note_draft' => 'Resumo: casal interessado em Trancoso (24/12 a 31/12).',
          'suggested_arrival_date' => '2026-12-24',
          'suggested_departure_date' => '2026-12-31',
          'travel_dates_evidence' => 'Áudio citando 24/12 a 31/12',
          'interests' => %w[Trancoso Casal]
        },
        provider_id: 'prov-1',
        provider_name: 'OpenRouter PSR',
        model: 'openai/gpt-6-luna',
        usage: { input_tokens: 200, output_tokens: 90 }
      }
    end

    service = described_class.new(
      conversation: conversation,
      user: agent,
      client: mock_client,
      context_builder: context_builder,
      thread_store: thread_store
    )

    first = service.call(quick_action: 'summarize_interests')
    second = service.call(message: 'Deixe a resposta mais curta', thread_id: first[:thread]['id'])

    expect(captured.first[:system]).to include('Porto Seguro Roteiros', '[Voice Message] Chegamos dia 24/12')
    expect(captured.first[:schema]).to eq(Psr::Copilot::ResponseSchema)
    expect(captured.last[:messages].length).to eq(3)
    expect(first[:assistant_message]['actions']).to include(
      'suggested_reply' => 'Olá! Confirmo o período de 24/12 a 31/12 para montarmos seu roteiro.',
      'private_note_draft' => 'Resumo: casal interessado em Trancoso (24/12 a 31/12).'
    )
    expect(first[:assistant_message].dig('actions', 'travel_dates')).to include(
      'data_de_chegada' => '2026-12-24',
      'fim_da_viagem' => '2026-12-31',
      'conflict' => true,
      'incoherent_with_existing' => false,
      'interests' => %w[Trancoso Casal]
    )
    expect(second[:thread]['messages'].size).to eq(4)
  end

  it 'sends the detailed QUICK_ACTIONS prompt to the LLM and stores a concise label on quick actions' do
    captured = nil
    allow(mock_client).to receive(:chat) do |**kwargs|
      captured = kwargs
      { content: { 'answer' => 'Resumo pronto.' }, provider_id: 'prov-1', provider_name: 'OpenRouter PSR', model: 'gpt-6-luna' }
    end

    service = described_class.new(
      conversation: conversation,
      user: agent,
      client: mock_client,
      context_builder: context_builder,
      thread_store: thread_store
    )
    result = service.call(quick_action: 'summarize_interests')

    expect(captured[:messages]).to eq(
      [{ role: 'user', content: described_class::QUICK_ACTIONS['summarize_interests'] }]
    )
    expect(result[:user_message]['content']).to eq(described_class::QUICK_ACTION_LABELS['summarize_interests'])
    expect(result[:thread]['title']).to eq(described_class::QUICK_ACTION_LABELS['summarize_interests'])
  end

  it 'falls back cleanly when provider returns plain text and drops incoherent travel dates' do
    allow(mock_client).to receive(:chat).and_return(
      { content: 'Resposta em markdown puro sem JSON', provider_id: 'prov-1', provider_name: 'Gateway', model: 'custom' },
      {
        content: {
          'answer' => 'Datas inválidas ignoradas.',
          'suggested_arrival_date' => '2026-12-31',
          'suggested_departure_date' => '2026-12-24'
        },
        provider_id: 'prov-1',
        provider_name: 'Gateway',
        model: 'custom'
      }
    )

    service = described_class.new(
      conversation: conversation,
      user: agent,
      client: mock_client,
      context_builder: context_builder,
      thread_store: thread_store
    )

    plain = service.call(message: 'Resumo rápido')
    incoherent = service.call(message: 'Extrair datas')

    expect(plain[:assistant_message]['content']).to eq('Resposta em markdown puro sem JSON')
    expect(plain[:assistant_message]['actions']).to eq({})
    expect(incoherent[:assistant_message]['actions']).not_to have_key('travel_dates')
  end

  it 'omits maxItems from ResponseSchema and caps normalized interests at 10' do
    schema_json = Psr::Copilot::ResponseSchema.new.to_json_schema
    interests_schema = schema_json.dig(:schema, :properties, :interests) || schema_json.dig('schema', 'properties', 'interests') ||
                       schema_json.dig(:properties, :interests) || schema_json.dig('properties', 'interests')

    expect(interests_schema).not_to have_key(:maxItems)
    expect(interests_schema).not_to have_key('maxItems')

    normalized = Psr::Copilot::ResponseNormalizer.new(contact: contact).normalize(
      'answer' => 'Lista longa de interesses.',
      'suggested_arrival_date' => '2026-12-24',
      'interests' => (1..15).map { |idx| "Passeio #{idx}" }
    )

    expect(normalized.dig(:actions, 'travel_dates', 'interests').size).to eq(Psr::Copilot::ResponseNormalizer::MAX_INTERESTS)
  end

  it 'omits travel_dates action for WhatsApp @g.us group conversations' do
    group_contact = create(:contact, account: account, identifier: '120363025555@g.us')
    group_conversation = create(:conversation, account: account, inbox: inbox, contact: group_contact, assignee: agent)
    allow(mock_client).to receive(:chat).and_return(
      content: {
        'answer' => 'Grupo mencionou viagem em dezembro.',
        'suggested_reply' => 'Olá pessoal!',
        'suggested_arrival_date' => '2026-12-24',
        'suggested_departure_date' => '2026-12-31'
      },
      provider_id: 'prov-1',
      provider_name: 'OpenRouter PSR',
      model: 'openai/gpt-6-luna'
    )

    service = described_class.new(
      conversation: group_conversation,
      user: agent,
      client: mock_client,
      context_builder: context_builder,
      thread_store: Psr::Copilot::ThreadStore.new(account: account, conversation: group_conversation, user: agent)
    )
    result = service.call(message: 'Resuma o grupo')

    expect(result[:assistant_message]['actions']).to include('suggested_reply' => 'Olá pessoal!')
    expect(result[:assistant_message]['actions']).not_to have_key('travel_dates')
    Redis::Alfred.delete(Psr::Copilot::ThreadStore.new(account: account, conversation: group_conversation, user: agent).storage_key)
  end

  it 'flags incoherent_with_existing and conflict when a partial date conflicts with the opposite saved date' do
    contact.update!(custom_attributes: { 'fim_da_viagem' => '2026-12-20T12:00:00.000Z' })
    normalized = Psr::Copilot::ResponseNormalizer.new(contact: contact).normalize(
      'answer' => 'Cliente mencionou chegada em 24/12.',
      'suggested_arrival_date' => '2026-12-24',
      'suggested_departure_date' => ''
    )

    expect(normalized.dig(:actions, 'travel_dates')).to include(
      'data_de_chegada' => '2026-12-24',
      'conflict' => true,
      'incoherent_with_existing' => true
    )
  end
end
