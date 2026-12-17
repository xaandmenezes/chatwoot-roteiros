require 'rails_helper'

RSpec.describe Viari::ShiftService do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, name: 'Camila Pós-Venda') }

  it 'fetches Viari escala_dia and maps the active attendant back to the Chatwoot user' do
    config = instance_double(Viari::Configuration, enabled?: true)
    allow(config).to receive(:actor_for).with(agent).and_return('viari-u-1')
    allow(Viari::Configuration).to receive(:for).with(account).and_return(config)

    settings = instance_double(Viari::Settings, entry: { 'actors' => { agent.id.to_s => 'viari-u-1' } })
    allow(Viari::Settings).to receive(:new).with(account).and_return(settings)

    client = instance_double(Viari::Client)
    allow(Viari::Client).to receive(:new).with(config, 'viari-u-1').and_return(client)
    allow(client).to receive(:get).with('escala_dia', { data: '2026-12-16', hora: '09:30' }).and_return(
      [200, { 'ok' => true, 'data' => {
        'data' => '2026-12-16',
        'horaAtual' => '09:30',
        'turnos' => [{ 'id' => 't1', 'nome' => 'Manhã', 'horaInicio' => '06:30', 'horaFim' => '14:00' }],
        'plantonistas' => [{
          'colaboradorId' => 'c1', 'usuarioId' => 'viari-u-1', 'nome' => 'Camila',
          'cargo' => 'Pós-Vendas', 'tipo' => 'TRABALHO', 'turnoNome' => 'Manhã',
          'turnoSigla' => 'M1', 'horaInicio' => '06:30', 'horaFim' => '14:00', 'emTurnoAgora' => true
        }],
        'plantonistaAtual' => {
          'colaboradorId' => 'c1', 'usuarioId' => 'viari-u-1', 'nome' => 'Camila',
          'cargo' => 'Pós-Vendas', 'tipo' => 'TRABALHO', 'turnoNome' => 'Manhã',
          'turnoSigla' => 'M1', 'horaInicio' => '06:30', 'horaFim' => '14:00', 'emTurnoAgora' => true
        }
      } }]
    )

    result = described_class.new(account: account, user: agent).fetch_current(date: '2026-12-16', hour: '09:30', skip_cache: true)

    expect(result[:available]).to be(true)
    expect(result[:plantonista_atual][:chatwoot_agent_id]).to eq(agent.id)
    expect(result[:plantonista_atual][:chatwoot_agent_name]).to eq('Camila Pós-Venda')
  end
end
