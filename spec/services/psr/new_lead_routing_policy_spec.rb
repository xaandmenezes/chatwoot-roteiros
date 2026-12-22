require 'rails_helper'

RSpec.describe Psr::NewLeadRoutingPolicy do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: true) }
  let(:cassia) { create(:user, account: account, role: :agent, email: 'cassia@example.com') }
  let(:vendas) { create(:user, account: account, role: :agent, email: 'vendas@example.com') }
  let!(:cassia_member) { create(:inbox_member, inbox: inbox, user: cassia) }
  let!(:vendas_member) { create(:inbox_member, inbox: inbox, user: vendas) }

  before do
    account.enable_features!(:assignment_v2)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with('PSR_NEW_LEADS_ONLY_AGENT_EMAIL', '').and_return('cassia@example.com')
    allow(ENV).to receive(:fetch).with('PSR_NEW_LEADS_ONLY_AGENT_ID', nil).and_return(nil)
    allow(ENV).to receive(:fetch).with('PSR_NEW_LEAD_MAX_MESSAGES', nil).and_return('4')
    allow(ENV).to receive(:fetch).with('PSR_NEW_LEAD_MAX_AGE_DAYS', nil).and_return('3')
  end

  describe '.filter_new_leads' do
    it 'includes only recent conversations with fewer than max real messages and no human reply' do
      new_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: new_lead, message_type: :incoming, content: 'Oi')

      old_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 5.days.ago)
      create(:message, account: account, conversation: old_lead, message_type: :incoming, content: 'Antigo')

      chatty_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      4.times { create(:message, account: account, conversation: chatty_lead, message_type: :incoming, content: 'Msg') }

      answered_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: answered_lead, message_type: :outgoing, sender: vendas, content: 'Oi!')

      result = described_class.filter_new_leads(inbox.conversations.unassigned.open)
      expect(result).to contain_exactly(new_lead)
    end
  end

  describe 'AutoAssignment::AssignmentService integration' do
    before do
      allow(inbox).to receive(:available_agents).and_return(inbox.inbox_members.where(user_id: [cassia.id, vendas.id]))
      allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
        cassia.id.to_s => 'online',
        vendas.id.to_s => 'online'
      )
    end

    it 'routes new leads only to the preferred agent and leaves legacy conversations unassigned' do
      new_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.hour.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: new_lead, message_type: :incoming, content: 'Quero info')

      legacy = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 5.days.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: legacy, message_type: :incoming, content: 'Voltei')

      assigned = AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment

      expect(assigned).to eq(1)
      expect(new_lead.reload.assignee).to eq(cassia)
      expect(legacy.reload.assignee).to be_nil
    end
  end

  describe '.exclude_preferred_agent' do
    it 'excludes the preferred agent from SLA reassignment targets' do
      expect(described_class.exclude_preferred_agent([cassia_member, vendas_member])).to eq([vendas_member])
    end
  end
end
