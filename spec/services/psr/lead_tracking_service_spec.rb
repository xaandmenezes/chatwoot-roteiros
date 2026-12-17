require 'rails_helper'

RSpec.describe Psr::LeadTrackingService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:agent_a) { create(:user, account: account, role: :agent, name: 'Ana Vendas') }
  let(:agent_b) { create(:user, account: account, role: :agent, name: 'Camila Pós-Venda') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent_b) }

  before do
    allow(Viari::ShiftService).to receive(:current_shift_metadata).and_return(
      { 'shift_name' => 'Manhã', 'shift_window' => '06:30-14:00', 'shift_attendant_name' => 'Camila Pós-Venda' }
    )
    allow(Viari::Configuration).to receive(:for).with(account).and_return(instance_double(Viari::Configuration, enabled?: false))
  end

  it 'tracks all participating agents and stage transitions with actor and active shift' do
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, sender: agent_a, content: 'Olá!')
    create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, sender: agent_b, content: 'Confirmação!')

    stage = account.psr_funnel_stages.create!(name: 'Negociação', slug: 'negociacao', role: 'open_quote', position: 1, color: '#F59E0B', active: true)
    Psr::ConversationStageService.new(conversation, actor: agent_a).assign_stage!(stage_id: stage.id)

    result = described_class.new(conversation: conversation, user: agent_b).call

    expect(result[:participants].pluck(:name)).to contain_exactly('Ana Vendas', 'Camila Pós-Venda')
    expect(result[:stage_history].first[:actor_name]).to eq('Ana Vendas')
    expect(result[:stage_history].first[:shift_name]).to eq('Manhã')
    expect(result[:stage_history].first[:shift_window]).to eq('06:30-14:00')
  end
end
