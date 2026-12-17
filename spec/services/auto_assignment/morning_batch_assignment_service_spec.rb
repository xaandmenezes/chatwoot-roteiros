require 'rails_helper'

RSpec.describe AutoAssignment::MorningBatchAssignmentService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
  let(:agent_a) { create(:user, account: account, role: :agent) }
  let(:agent_b) { create(:user, account: account, role: :agent) }
  let(:agent_c) { create(:user, account: account, role: :agent) }

  before do
    inbox.update!(enable_auto_assignment: true)
    [agent_a, agent_b, agent_c].each do |agent|
      create(:inbox_member, inbox: inbox, user: agent)
      create(:team_member, team: sales_team, user: agent)
    end
  end

  it 'distributes overnight unassigned leads equally across all 3 sales agents regardless of online status' do
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return({})
    conversations = Array.new(6) { create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil) }

    assigned = described_class.new(inbox: inbox).perform

    expect(assigned).to eq(6)
    counts = conversations.map { |conv| conv.reload.assignee_id }.tally
    expect(counts).to eq({ agent_a.id => 2, agent_b.id => 2, agent_c.id => 2 })
  end
end
