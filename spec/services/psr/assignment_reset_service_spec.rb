require 'rails_helper'

RSpec.describe Psr::AssignmentResetService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account, enable_auto_assignment: true) }
  let!(:atendimento_team) { create(:team, account: account, name: 'Atendimento') }
  let!(:policy) { create(:assignment_policy, account: account, exclude_older_than_hours: 168) }
  let(:cassia) { create(:user, account: account, role: :agent, email: 'cassia@example.com') }
  let(:vendas) { create(:user, account: account, role: :agent, email: 'vendas@example.com') }

  before do
    create(:inbox_member, inbox: inbox, user: cassia)
    create(:inbox_member, inbox: inbox, user: vendas)
  end

  let(:real_time) { 2.days.ago.change(usec: 0) }
  let!(:vendas_chat) do
    chat = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 4.days.ago)
    create(:message, account: account, conversation: chat, message_type: :outgoing, sender: vendas, created_at: real_time)
    chat.update_columns(last_activity_at: Time.current) # rubocop:disable Rails/SkipsModelValidations
    chat
  end
  let!(:cassia_answered) do
    chat = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 5.days.ago)
    create(:message, account: account, conversation: chat, message_type: :outgoing, sender: cassia, created_at: 1.day.ago)
    chat
  end
  let!(:new_lead) do
    chat = create(:conversation, account: account, inbox: inbox, assignee: nil, team: nil, created_at: 1.hour.ago)
    create(:message, account: account, conversation: chat, message_type: :incoming, content: 'Oi')
    chat
  end
  let!(:legacy_chat) do
    chat = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 10.days.ago)
    create(:message, account: account, conversation: chat, message_type: :incoming, created_at: 10.days.ago)
    chat
  end

  it 'reports counts without mutating records in dry-run mode' do
    dry_result = described_class.new(account_id: account.id, preferred_agent_email: cassia.email, apply: false).perform

    expect(dry_result).to include(
      apply: false,
      restored_to_last_responder: 1,
      kept_with_responder: 1,
      assigned_to_preferred: 1,
      unassigned_legacy: 1
    )
    expect(vendas_chat.reload.assignee).to eq(cassia)
  end

  it 'recalculates last_activity_at, restores answered chats, routes new leads, and unassigns legacy chats when applied' do
    apply_result = described_class.new(account_id: account.id, preferred_agent_email: cassia.email, apply: true).perform

    expect(apply_result[:apply]).to be(true)
    expect(vendas_chat.reload).to have_attributes(assignee: vendas, last_activity_at: real_time)
    expect(cassia_answered.reload.assignee).to eq(cassia)
    expect(new_lead.reload).to have_attributes(assignee: cassia, team: atendimento_team)
    expect(legacy_chat.reload.assignee).to be_nil
    expect(inbox.reload.default_team_id).to eq(atendimento_team.id)
    expect(policy.reload.exclude_older_than_hours).to eq(72)
  end
end
