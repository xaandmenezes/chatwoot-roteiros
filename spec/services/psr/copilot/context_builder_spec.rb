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

  it 'reads Viari summary only when linked and authorized, and rescues Viari errors cleanly' do
    actor = SecureRandom.uuid
    tenant = SecureRandom.uuid
    customer = SecureRandom.uuid
    config = { origin: 'https://example.org', namespace: 'sandbox', api_key: 'fixture-key', actors: { agent.id.to_s => actor } }
    client = instance_double(Viari::Client)

    with_modified_env(VIARI_CHATWOOT_ACCOUNTS: { account.id => config }.to_json, VIARI_CHATWOOT_SIGNING_SECRET: 'x' * 40) do
      scope = Viari::Configuration.new(config.deep_stringify_keys).binding_scope(tenant)
      Viari::ContactBinding.new(contact, scope).bind(customer)
      allow(Viari::Client).to receive(:new).and_return(client)
      allow(client).to receive(:get).with('capacidades').and_return([200, { 'ok' => true, 'data' => { 'tenantId' => tenant } }])
      summary_data = {
        'cliente' => { 'nome' => 'Ana Souza' },
        'negociacoes' => [{ 'tipo' => 'orcamento', 'codigo' => 'ORC-55' }]
      }
      allow(client).to receive(:get).with('resumo_comercial', eq('clienteId' => customer)).and_return(
        [200, { 'ok' => true, 'data' => summary_data }]
      )

      viari_result = Psr::Copilot::ViariContextService.new(conversation: conversation, user: agent).call
      expect(viari_result[:linked]).to be(true)
      expect(viari_result[:text]).to include('Ana Souza', 'ORC-55')

      allow(client).to receive(:get).with('capacidades').and_raise(Viari::Client::Unavailable)
      degraded = Psr::Copilot::ViariContextService.new(conversation: conversation, user: agent).call
      expect(degraded).to eq(linked: false, text: nil)
    end
  end
end
