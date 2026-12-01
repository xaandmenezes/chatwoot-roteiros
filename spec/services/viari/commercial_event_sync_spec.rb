require 'rails_helper'

RSpec.describe Viari::CommercialEventSync do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent, name: 'Maria Vendas') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:actor_id) { SecureRandom.uuid }
  let(:sync) { described_class.new(conversation, user: agent, viari_actor: actor_id) }

  it 'applies automatic tags and records audit entries for quote, reservation, OS, and payment' do
    quote_stage = create(:psr_funnel_stage, account: account, name: 'Orçamento', role: 'open_quote', label_titles: ['orcamento-enviado'])
    paid_stage = create(:psr_funnel_stage, account: account, name: 'Pago', role: 'converted', label_titles: ['venda-paga'])

    negociacoes = [
      {
        'id' => 'orcamento:1',
        'tipo' => 'orcamento',
        'codigo' => 'ORC-001',
        'orcamentoIds' => ['1'],
        'grupoIds' => [],
        'reservaIds' => [],
        'gerencial' => { 'vendedorNome' => 'Maria Viari', 'criadoEm' => '2026-12-01T10:00:00Z', 'pagamentosAprovadosCount' => 0 }
      },
      {
        'id' => 'os:2',
        'tipo' => 'os',
        'codigo' => 'OS-002',
        'orcamentoIds' => ['1'],
        'grupoId' => '2',
        'grupoIds' => ['2'],
        'reservaIds' => ['res-1'],
        'financeiro' => { 'pago' => 250.0 },
        'gerencial' => { 'vendedorNome' => 'Maria Viari', 'criadoEm' => '2026-12-01T11:00:00Z', 'pagamentosAprovadosCount' => 1 }
      }
    ]

    sync.sync_from_summary(negociacoes)
    conversation.reload

    expect(conversation.label_list).to include('venda-paga')
    expect(conversation.label_list).not_to include('orcamento-enviado', 'viari-reserva', 'viari-os')
    audit = described_class.audit_for(conversation)
    expect(audit.map { |e| e['event'] }).to eq(%w[orcamento reserva os pagamento])
    expect(audit.first['tag']).to eq('orcamento-enviado')
    expect(audit.first['vendedor_nome']).to eq('Maria Viari')
    expect(audit.first['applied_at']).to be_present

    transitions = conversation.psr_stage_transitions.where(source: 'viari')
    expect(transitions.pluck(:stage_id)).to contain_exactly(quote_stage.id, paid_stage.id)
    expect(transitions.active.pluck(:stage_id)).to eq([paid_stage.id])
  end
end
