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

  context 'with 72h policy, team visibility restriction and only_new_leads agents' do
    let(:policy) { create(:assignment_policy, account: account, exclude_older_than_hours: 72) }

    before do
      inbox.update!(restrict_visibility_by_team: true)
      create(:inbox_assignment_policy, inbox: inbox, assignment_policy: policy)
      account.account_users.find_by!(user: agent_a).update!(only_new_leads: true)
      account.account_users.find_by!(user: agent_b).update!(only_new_leads: true)
    end

    it 'skips stale (>72h), no-team, and outgoing-last old chats while assigning active returning clients to legacy agent' do
      stale = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                    created_at: 10.days.ago, last_activity_at: 5.days.ago)
      no_team = create(:conversation, account: account, inbox: inbox, team: nil, assignee: nil,
                                      created_at: 2.hours.ago, last_activity_at: 2.hours.ago)
      old_outgoing_last = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                                created_at: 10.days.ago, last_activity_at: 2.hours.ago)
      create(:message, account: account, conversation: old_outgoing_last, message_type: :incoming, created_at: 3.hours.ago)
      create(:message, account: account, conversation: old_outgoing_last, message_type: :outgoing, sender: agent_c, created_at: 2.hours.ago)

      old_active = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                         created_at: 10.days.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: old_active, message_type: :incoming, created_at: 1.hour.ago)

      assigned = described_class.new(inbox: inbox).perform

      expect(assigned).to eq(1)
      expect([stale.reload.assignee, no_team.reload.assignee, old_outgoing_last.reload.assignee]).to all(be_nil)
      expect(old_active.reload.assignee).to eq(agent_c)
    end

    it 'splits overnight new leads via round robin even when the legacy agent holds many open conversations' do
      5.times { create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: agent_c) }
      new_leads = Array.new(3) do
        conv = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                     created_at: 2.hours.ago, last_activity_at: 2.hours.ago)
        create(:message, account: account, conversation: conv, message_type: :incoming, created_at: 2.hours.ago)
        conv
      end

      assigned = described_class.new(inbox: inbox).perform

      expect(assigned).to eq(3)
      expect(new_leads.map { |conv| conv.reload.assignee }).to contain_exactly(agent_a, agent_b, agent_c)
    end
  end
end
