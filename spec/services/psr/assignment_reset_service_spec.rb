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

  it 'recalculates last_activity_at, restores answered chats, routes new leads to preferred agent, and unassigns legacy chats' do
    real_time = 2.days.ago.change(usec: 0)

    # 1) Answered by vendas, but wrongly assigned to cassia
    vendas_chat = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 4.days.ago)
    create(:message, account: account, conversation: vendas_chat, message_type: :outgoing, sender: vendas, created_at: real_time)
    vendas_chat.update_columns(last_activity_at: Time.current) # rubocop:disable Rails/SkipsModelValidations

    # 2) Answered by cassia -> stays with cassia
    cassia_answered = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 5.days.ago)
    create(:message, account: account, conversation: cassia_answered, message_type: :outgoing, sender: cassia, created_at: 1.day.ago)

    # 3) New lead (< 3 days, < 4 messages, no human reply) -> assigned to cassia + atendimento team
    new_lead = create(:conversation, account: account, inbox: inbox, assignee: nil, team: nil, created_at: 1.hour.ago)
    create(:message, account: account, conversation: new_lead, message_type: :incoming, content: 'Oi')

    # 4) Old legacy chat (> 3 days, no human reply, wrongly assigned to cassia) -> unassigned
    legacy_chat = create(:conversation, account: account, inbox: inbox, assignee: cassia, created_at: 10.days.ago)
    create(:message, account: account, conversation: legacy_chat, message_type: :incoming, created_at: 10.days.ago)

    # Dry run does not mutate
    dry_result = described_class.new(
      account_id: account.id,
      preferred_agent_email: cassia.email,
      apply: false
    ).perform

    expect(dry_result[:apply]).to be(false)
    expect(dry_result[:restored_to_last_responder]).to eq(1)
    expect(dry_result[:kept_with_responder]).to eq(1)
    expect(dry_result[:assigned_to_preferred]).to eq(1)
    expect(dry_result[:unassigned_legacy]).to eq(1)
    expect(vendas_chat.reload.assignee).to eq(cassia)

    # Apply executes changes cleanly
    apply_result = described_class.new(
      account_id: account.id,
      preferred_agent_email: cassia.email,
      apply: true
    ).perform

    expect(apply_result[:apply]).to be(true)
    expect(vendas_chat.reload.assignee).to eq(vendas)
    expect(vendas_chat.last_activity_at).to eq(real_time)
    expect(cassia_answered.reload.assignee).to eq(cassia)
    expect(new_lead.reload.assignee).to eq(cassia)
    expect(new_lead.team).to eq(atendimento_team)
    expect(legacy_chat.reload.assignee).to be_nil
    expect(inbox.reload.default_team_id).to eq(atendimento_team.id)
    expect(policy.reload.exclude_older_than_hours).to eq(72)
  end
end
