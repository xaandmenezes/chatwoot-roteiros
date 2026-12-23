require 'rails_helper'

RSpec.describe Psr::NewLeadRoutingPolicy do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: true) }
  let(:admin_bridge) { create(:user, account: account, role: :administrator, email: 'admin@example.com') }
  let(:cassia) { create(:user, account: account, role: :agent, email: 'cassia@example.com') }
  let(:vendas) { create(:user, account: account, role: :agent, email: 'vendas@example.com') }
  let!(:cassia_member) { create(:inbox_member, inbox: inbox, user: cassia) }
  let!(:vendas_member) { create(:inbox_member, inbox: inbox, user: vendas) }

  before do
    account.enable_features!(:assignment_v2)
    account.account_users.find_by!(user: cassia).update!(only_new_leads: true)
  end

  describe '.new_lead?' do
    it 'treats recent incoming leads with an automated admin greeting as new leads, excluding legacy and outbound-only chats' do
      new_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: new_lead, message_type: :incoming, content: 'Oi')
      create(:message, account: account, conversation: new_lead, message_type: :outgoing, sender: admin_bridge, content: 'Bem-vindo!')
      3.times { create(:message, account: account, conversation: new_lead, message_type: :incoming, content: 'Detalhes') }

      outbound_only = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: outbound_only, message_type: :outgoing, sender: admin_bridge, content: 'Avalie no Google')

      ongoing_umbler = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: ongoing_umbler, message_type: :incoming, content: 'Oi')
      2.times { create(:message, account: account, conversation: ongoing_umbler, message_type: :outgoing, sender: admin_bridge, content: 'Resp') }

      old_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 5.days.ago)
      create(:message, account: account, conversation: old_lead, message_type: :incoming, content: 'Antigo')

      agent_answered = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.day.ago)
      create(:message, account: account, conversation: agent_answered, message_type: :incoming, content: 'Oi')
      create(:message, account: account, conversation: agent_answered, message_type: :outgoing, sender: vendas, content: 'Oi!')

      expect(described_class.new_lead?(new_lead)).to be(true)
      expect(described_class.new_lead?(outbound_only)).to be(false)
      expect(described_class.new_lead?(ongoing_umbler)).to be(false)
      expect(described_class.new_lead?(old_lead)).to be(false)
      expect(described_class.new_lead?(agent_answered)).to be(false)
    end

    it 'treats a newly created or unsaved conversation with zero messages yet as a new lead' do
      just_created = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: Time.current)
      unsaved = Conversation.new(account: account, inbox: inbox)

      expect(described_class.new_lead?(just_created)).to be(true)
      expect(described_class.new_lead?(unsaved)).to be(true)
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

    it 'splits new leads across all agents and keeps legacy conversations away from only_new_leads agents' do
      new_lead_one = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 2.hours.ago, last_activity_at: 2.hours.ago)
      create(:message, account: account, conversation: new_lead_one, message_type: :incoming, content: 'Oi 1')
      create(:message, account: account, conversation: new_lead_one, message_type: :outgoing, sender: admin_bridge, content: 'Boas-vindas')

      new_lead_two = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 1.hour.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: new_lead_two, message_type: :incoming, content: 'Oi 2')

      legacy = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 5.days.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: legacy, message_type: :incoming, content: 'Voltei')

      assigned = AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment

      expect(assigned).to eq(3)
      expect([new_lead_one.reload.assignee, new_lead_two.reload.assignee]).to contain_exactly(cassia, vendas)
      expect(legacy.reload.assignee).to eq(vendas)
    end

    it 'prioritizes new leads ahead of older backlog and skips outbound-only postsale chats' do
      old_active = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 20.days.ago, last_activity_at: 1.hour.ago)
      create(:message, account: account, conversation: old_active, message_type: :incoming, content: 'Voltei')

      outbound_postsale = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 2.days.ago, last_activity_at: 2.days.ago)
      create(:message, account: account, conversation: outbound_postsale, message_type: :outgoing, sender: admin_bridge, content: 'Avalie')

      brand_new = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 5.minutes.ago, last_activity_at: 5.minutes.ago)
      create(:message, account: account, conversation: brand_new, message_type: :incoming, content: 'Quero passeio')

      assigned = AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment(limit: 1)

      expect(assigned).to eq(1)
      expect(brand_new.reload.assignee).to be_in([cassia, vendas])
      expect(old_active.reload.assignee).to be_nil
      expect(outbound_postsale.reload.assignee).to be_nil
    end
  end

  describe '.exclude_only_new_leads_agents' do
    it 'excludes only_new_leads agents from SLA reassignment targets and integer id lists' do
      expect(described_class.exclude_only_new_leads_agents([cassia_member, vendas_member], account_id: account.id)).to eq([vendas_member])
      expect(described_class.exclude_only_new_leads_agents([cassia.id, vendas.id], account_id: account.id)).to eq([vendas.id])
    end
  end

  describe 'AssignmentHandler team auto-assignment integration' do
    let(:sales_team) { create(:team, account: account, name: 'atendimento', allow_auto_assign: true) }

    before do
      create(:team_member, team: sales_team, user: cassia)
      create(:team_member, team: sales_team, user: vendas)
      allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
        cassia.id.to_s => 'online',
        vendas.id.to_s => 'online'
      )
    end

    it 'never assigns an old reopened conversation to an only_new_leads agent when team is set' do
      old_conv = create(:conversation, account: account, inbox: inbox, assignee: nil, created_at: 10.days.ago)
      create(:message, account: account, conversation: old_conv, message_type: :incoming, content: 'Oi novamente')

      old_conv.update!(team: sales_team)

      expect(old_conv.reload.assignee).to eq(vendas)
    end
  end
end
