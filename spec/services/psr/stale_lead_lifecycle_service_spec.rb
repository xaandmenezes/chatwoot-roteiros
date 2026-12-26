require 'rails_helper'

RSpec.describe Psr::StaleLeadLifecycleService do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
  let(:post_sale_team) { create(:team, account: account, name: 'pós-venda', allow_auto_assign: false) }
  let(:now) { Time.zone.parse('2026-12-16 14:00:00 UTC') }

  before do
    sales_team
    post_sale_team
  end

  it 'migrates sales leads without customer response for more than 7 days to post-sale team' do
    contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2027-01-15T12:00:00.000Z' })
    stale = create(:conversation, account: account, inbox: inbox, contact: contact, team: sales_team, last_activity_at: now - 8.days)
    fresh = create(:conversation, account: account, inbox: inbox, team: sales_team, last_activity_at: now - 2.days)

    result = described_class.new(account: account, now: now).perform

    expect(result).to eq({ migrated: 1, auto_closed: 0 })
    expect(stale.reload.team_id).to eq(post_sale_team.id)
    expect(stale.label_list).to include(described_class::INACTIVE_LABEL)
    expect(stale.custom_attributes[described_class::MIGRATED_AT_KEY]).to eq(now.iso8601)
    expect(fresh.reload.team_id).to eq(sales_team.id)
  end

  it 'does not grant shared_access to the previous sales assignee when migrating 7-day stale leads' do
    sales_agent = create(:user, account: account, role: :agent)
    create(:inbox_member, inbox: inbox, user: sales_agent)
    create(:team_member, team: sales_team, user: sales_agent)
    contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2027-01-15T12:00:00.000Z' })
    stale = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      team: sales_team,
      assignee: sales_agent,
      last_activity_at: now - 8.days
    )

    described_class.new(account: account, now: now).perform

    expect(stale.reload.team_id).to eq(post_sale_team.id)
    expect(Conversations::SharedAccess.shared_with?(stale, sales_agent)).to be(false)
  end

  it 'auto-closes inactive post-sale leads after 30 days while preserving contact attributes and labels' do
    contact = create(:contact, account: account, custom_attributes: { 'data_de_chegada' => '2027-01-15T12:00:00.000Z' })
    contact.update_labels(['interesse-trancoso'])
    inactive = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      team: post_sale_team,
      last_activity_at: now - 31.days,
      custom_attributes: { described_class::MIGRATED_AT_KEY => (now - 24.days).iso8601 }
    )

    result = described_class.new(account: account, now: now).perform

    expect(result).to eq({ migrated: 0, auto_closed: 1 })
    expect(inactive.reload).to be_resolved
    expect(inactive.custom_attributes[described_class::AUTO_CLOSED_AT_KEY]).to eq(now.iso8601)
    expect(contact.reload.custom_attributes['data_de_chegada']).to eq('2027-01-15T12:00:00.000Z')
    expect(contact.label_list).to include('interesse-trancoso')
  end

  it 'does not migrate leads tagged as paid/booked' do
    paid = create(:conversation, account: account, inbox: inbox, team: sales_team, last_activity_at: now - 10.days)
    paid.update_labels(['pago'])

    result = described_class.new(account: account, now: now).perform

    expect(result).to eq({ migrated: 0, auto_closed: 0 })
    expect(paid.reload.team_id).to eq(sales_team.id)
  end
end
