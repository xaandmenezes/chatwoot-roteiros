require 'rails_helper'

RSpec.describe 'Conversation Viari travel dates sync', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:headers) { agent.create_new_auth_token.merge('Idempotency-Key' => SecureRandom.uuid) }
  let(:path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/viari" }
  let(:actor) { SecureRandom.uuid }
  let(:tenant) { SecureRandom.uuid }
  let(:customer) { SecureRandom.uuid }
  let(:configuration) { { origin: 'https://example.org', namespace: 'sandbox', api_key: 'fixture-key', actors: { agent.id.to_s => actor } } }
  let(:client) { instance_double(Viari::Client) }

  around do |example|
    with_modified_env(VIARI_CHATWOOT_ACCOUNTS: { account.id => configuration }.to_json, VIARI_CHATWOOT_SIGNING_SECRET: 'x' * 40) { example.run }
  end

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    allow(Viari::Client).to receive(:new).and_return(client)
    allow(client).to receive(:get).with('capacidades').and_return(
      [200, { 'ok' => true, 'data' => { 'tenantId' => tenant, 'acoes' => [] } }]
    )
    scope = Viari::Configuration.new(configuration.deep_stringify_keys).binding_scope(tenant)
    Viari::ContactBinding.new(conversation.contact, scope).bind(customer)
  end

  it 'includes YYYY-MM-DD dataChegada and dataPartida in cliente_criar native prefill only when present' do
    Viari::ContactLink.where(contact_id: conversation.contact.id).delete_all
    conversation.contact.update!(custom_attributes: {
                                   'data_de_chegada' => '2026-12-24T12:00:00.000Z',
                                   'fim_da_viagem' => '2026-12-31T03:00:00.000Z'
                                 })

    expected_prefill = {
      'nome' => conversation.contact.name.to_s.strip.presence,
      'telefone' => conversation.contact.phone_number.to_s.strip.presence,
      'email' => conversation.contact.email.to_s.strip.presence,
      'dataChegada' => '2026-12-24',
      'dataPartida' => '2026-12-31'
    }.compact

    expect(client).to receive(:post).with(
      'abrir_nativo',
      { dados: { 'destino' => 'cliente_criar', 'prefill' => expected_prefill } },
      headers.fetch('Idempotency-Key')
    ).and_return([200, { 'ok' => true, 'data' => { 'url' => 'https://example.org/atendimento/nativo?t=1', 'mode' => 'iframe' } }])

    post path, params: { acao: 'abrir_nativo', dados: { destino: 'cliente_criar' } }, headers: headers, as: :json
    expect(response).to have_http_status(:ok)
  end

  it 'syncs travel dates from cliente_detalhe into contact custom_attributes' do
    allow(client).to receive(:get).with('cliente_detalhe', 'clienteId' => customer).and_return(
      [200, { 'ok' => true, 'data' => { 'cliente' => { 'id' => customer, 'dataChegada' => '2027-01-10', 'dataPartida' => '2027-01-18' } } }]
    )

    get path, params: { acao: 'cliente_detalhe' }, headers: headers

    expect(response).to have_http_status(:ok), response.body
    expect(conversation.contact.reload.custom_attributes).to include(
      'data_de_chegada' => '2027-01-10T12:00:00.000Z',
      'fim_da_viagem' => '2027-01-18T12:00:00.000Z'
    )
  end

  it 'syncs travel dates from orcamento_criar and cliente_editar commands' do
    allow(client).to receive(:post).with('orcamento_criar', anything, anything).and_return(
      [200, { 'ok' => true, 'data' => { 'id' => SecureRandom.uuid } }]
    )

    post path,
         params: { acao: 'orcamento_criar', dados: { periodoInicio: '2027-02-01', periodoFim: '2027-02-07' } },
         headers: headers,
         as: :json

    expect(response).to have_http_status(:ok), response.body
    expect(conversation.contact.reload.custom_attributes).to include(
      'data_de_chegada' => '2027-02-01T12:00:00.000Z',
      'fim_da_viagem' => '2027-02-07T12:00:00.000Z'
    )
  end

  it 'rescues sync failures silently without impacting Viari responses' do
    allow(Psr::TravelDates::ViariSync).to receive(:sync_from_payload).and_raise(StandardError, 'Sync boom')
    allow(client).to receive(:get).with('cliente_detalhe', 'clienteId' => customer).and_return(
      [200, { 'ok' => true, 'data' => { 'cliente' => { 'id' => customer, 'dataChegada' => '2027-01-10' } } }]
    )

    get path, params: { acao: 'cliente_detalhe' }, headers: headers

    expect(response).to have_http_status(:ok), response.body
    expect(response.parsed_body.dig('data', 'cliente', 'id')).to eq(customer)
  end
end
