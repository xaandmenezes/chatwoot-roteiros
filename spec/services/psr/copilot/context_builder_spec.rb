require 'rails_helper'

RSpec.describe Psr::Copilot::ContextBuilder do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) do
    create(
      :contact,
      account: account,
      name: 'Ana Souza',
      custom_attributes: {
        'data_de_chegada' => '2026-12-24T12:00:00.000Z',
        'fim_da_viagem' => '2026-12-31T12:00:00.000Z',
        'hotel' => 'Resort Bahia'
      },
      additional_attributes: {
        'psr_travel_dates_meta' => { 'interests' => %w[Trancoso Casal] }
      }
    )
  end
  let(:agent) { create(:user, account: account, role: :agent, name: 'Mariana Costa') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }

  def create_audio_message(text)
    message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      sender: contact,
      message_type: :incoming,
      content: nil
    )
    attachment = message.attachments.create!(account: account, file_type: :audio)
    Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: text)
    message
  end

  it 'assembles conversation history, Whisper transcripts, private notes, contact dates, and read-only Viari summary' do
    create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                     message_type: :incoming, content: 'Oi! Vamos em 2 adultos.')
    create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                     message_type: :outgoing, private: true, content: 'Cliente VIP do Instagram')
    create_audio_message('Queremos passeio para Trancoso e Recife de Fora.')

    viari_double = instance_double(
      Psr::Copilot::ViariContextService,
      call: { linked: true, text: "Cliente Viari: Ana Souza\n- orcamento | ORC-101 | enviado | 2026-12-24 a 2026-12-31" }
    )

    result = described_class.new(conversation: conversation, user: agent, viari_context_service: viari_double).build

    expect(result[:text]).to include(
      'Ana Souza',
      '2026-12-24',
      '2026-12-31',
      'Resort Bahia',
      'Trancoso, Casal',
      '[Voice Message] Queremos passeio para Trancoso e Recife de Fora.',
      '[Private Note] Support Agent: Cliente VIP do Instagram',
      'ORC-101'
    )
    expect(result[:sources]).to include(
      message_count: 3,
      audio_transcripts: 1,
      viari_linked: true,
      travel_dates_present: true
    )
  end

  it 'keeps recent public customer messages even when many private audit notes exist' do
    create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                     message_type: :incoming, content: 'Mensagem publica importante do cliente')
    15.times do |idx|
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: agent,
                       message_type: :outgoing, private: true, content: "Auditoria Viari ##{idx + 1}")
    end

    viari_double = instance_double(Psr::Copilot::ViariContextService, call: { linked: false, text: nil })
    result = described_class.new(conversation: conversation, user: agent, viari_context_service: viari_double).build

    expect(result[:text]).to include('Mensagem publica importante do cliente')
    expect(result[:text]).to include('Auditoria Viari #15')
    expect(result[:text]).not_to include('Auditoria Viari #1\n')
    expect(result[:sources][:message_count]).to eq(11)
  end

  it 'caches Viari summary in Redis and filters linked_hint? by integration_scope' do
    actor = SecureRandom.uuid
    tenant = SecureRandom.uuid
    customer = SecureRandom.uuid
    config = { origin: 'https://example.org', namespace: 'sandbox', api_key: 'fixture-key', actors: { agent.id.to_s => actor } }
    client = instance_double(Viari::Client)
    viari_service = Psr::Copilot::ViariContextService.new(conversation: conversation, user: agent)

    with_modified_env(VIARI_CHATWOOT_ACCOUNTS: { account.id => config }.to_json, VIARI_CHATWOOT_SIGNING_SECRET: 'x' * 40) do
      viari_config = Viari::Configuration.new(config.deep_stringify_keys)
      scope = viari_config.binding_scope(tenant)
      Viari::ContactBinding.new(contact, scope).bind(customer)
      allow(Viari::Client).to receive(:new).and_return(client)
      expect(client).to receive(:get).with('capacidades').once.and_return([200, { 'ok' => true, 'data' => { 'tenantId' => tenant } }])
      summary_data = {
        'cliente' => { 'nome' => 'Ana Souza' },
        'negociacoes' => [{ 'tipo' => 'orcamento', 'codigo' => 'ORC-55' }]
      }
      expect(client).to receive(:get).with('resumo_comercial', eq('clienteId' => customer)).once.and_return(
        [200, { 'ok' => true, 'data' => summary_data }]
      )

      first_result = viari_service.call
      cached_result = Psr::Copilot::ViariContextService.new(conversation: conversation, user: agent).call
      expect(first_result[:linked]).to be(true)
      expect(first_result[:text]).to include('Ana Souza', 'ORC-55')
      expect(cached_result).to eq(first_result)
      expect(Redis::Alfred.ttl(viari_service.cache_key)).to be_between(1, Psr::Copilot::ViariContextService::CACHE_TTL)

      Viari::ContactLink.find_by!(contact_id: contact.id).update!(integration_scope: 'other-scope')
      expect(viari_service.linked_hint?).to be(false)

      Redis::Alfred.delete(viari_service.cache_key)
      Redis::Alfred.delete(viari_service.send(:scope_cache_key, viari_config))
    end
  end

  it 'rescues Viari errors cleanly without caching failures' do
    actor = SecureRandom.uuid
    tenant = SecureRandom.uuid
    customer = SecureRandom.uuid
    config = { origin: 'https://example.org', namespace: 'sandbox', api_key: 'fixture-key', actors: { agent.id.to_s => actor } }
    client = instance_double(Viari::Client)
    viari_service = Psr::Copilot::ViariContextService.new(conversation: conversation, user: agent)

    with_modified_env(VIARI_CHATWOOT_ACCOUNTS: { account.id => config }.to_json, VIARI_CHATWOOT_SIGNING_SECRET: 'x' * 40) do
      scope = Viari::Configuration.new(config.deep_stringify_keys).binding_scope(tenant)
      Viari::ContactBinding.new(contact, scope).bind(customer)
      allow(Viari::Client).to receive(:new).and_return(client)
      allow(client).to receive(:get).with('capacidades').and_raise(Viari::Client::Unavailable)

      expect(viari_service.call).to eq(linked: false, text: nil)
      expect(Redis::Alfred.get(viari_service.cache_key)).to be_nil
    end
  end

  it 'includes the accumulated conversation Recap right before the transcript when present' do
    create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                     message_type: :incoming, content: 'Oi! Vamos confirmar o passeio de Trancoso.')
    Psr::ConversationRecap.create!(
      account: account,
      conversation: conversation,
      summary_text: 'Casal interessado em Trancoso e Recife de Fora entre 24/12 e 31/12. Aguardando pagamento do sinal.'
    )

    viari_double = instance_double(Psr::Copilot::ViariContextService, call: { linked: false, text: nil })
    result = described_class.new(conversation: conversation, user: agent, viari_context_service: viari_double).build

    recap_heading = "Resumo acumulado da conversa (Recap):\n" \
                    'Casal interessado em Trancoso e Recife de Fora entre 24/12 e 31/12. Aguardando pagamento do sinal.'
    expect(result[:text]).to include(recap_heading)
    expect(result[:text].index(recap_heading)).to be < result[:text].index('Histórico da conversa')
  end
end
