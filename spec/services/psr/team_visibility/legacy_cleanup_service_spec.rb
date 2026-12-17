require 'rails_helper'

RSpec.describe Psr::TeamVisibility::LegacyCleanupService do
  let(:account) { create(:account) }
  let(:atendimento_team) { create(:team, account: account, name: 'atendimento') }
  let(:pos_venda_team) { create(:team, account: account, name: 'pos venda', allow_auto_assign: false) }
  let(:inbox) { create(:inbox, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    create(:team_member, team: atendimento_team, user: agent)
  end

  it 'reports counts in dry-run mode without modifying records' do
    legacy_conv = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: agent)
    create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil)

    dry_result = described_class.new(
      account_id: account.id,
      inbox_id: inbox.id,
      exclude_team_ids: [pos_venda_team.id],
      apply: false
    ).perform

    expect(dry_result[:dry_run]).to be(true)
    expect(dry_result[:total_matched]).to eq(1)
    expect(dry_result[:updated_count]).to eq(0)
    expect(legacy_conv.reload.assignee_id).to eq(agent.id)
  end

  it 'clears legacy assignee and team in batches while preserving excluded teams when apply is true' do
    legacy_conv = create(:conversation, account: account, inbox: inbox, team: atendimento_team, assignee: agent)
    pos_venda_conv = create(:conversation, account: account, inbox: inbox, team: pos_venda_team, assignee: nil)

    apply_result = described_class.new(
      account_id: account.id,
      inbox_id: inbox.id,
      exclude_team_ids: [pos_venda_team.id],
      apply: true
    ).perform

    expect(apply_result[:dry_run]).to be(false)
    expect(apply_result[:updated_count]).to eq(1)
    expect(legacy_conv.reload.assignee_id).to be_nil
    expect(legacy_conv.team_id).to be_nil
    expect(pos_venda_conv.reload.team_id).to eq(pos_venda_team.id)
  end
end
