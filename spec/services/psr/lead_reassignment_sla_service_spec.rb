require 'rails_helper'

RSpec.describe Psr::LeadReassignmentSlaService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
  let(:agent_a) { create(:user, account: account, role: :agent, name: 'Ana') }
  let(:agent_b) { create(:user, account: account, role: :agent, name: 'Bia') }
  let(:agent_c) { create(:user, account: account, role: :agent, name: 'Carla') }
  let(:tz) { ActiveSupport::TimeZone['America/Bahia'] }

  before do
    inbox.update!(enable_auto_assignment: true)
    [agent_a, agent_b, agent_c].each do |agent|
      create(:inbox_member, inbox: inbox, user: agent)
      create(:team_member, team: sales_team, user: agent)
    end
  end

  it 'reassigns unanswered lead after 3 business hours to the online agent with fewest open leads' do
    now = tz.local(2026, 12, 16, 12, 0, 0)
    assigned_at = tz.local(2026, 12, 16, 8, 30, 0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      agent_a.id.to_s => 'online',
      agent_b.id.to_s => 'online',
      agent_c.id.to_s => 'online'
    )

    # Give agent_b 2 existing open leads and agent_c 0 open leads
    2.times { create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: agent_b, first_reply_created_at: now) }

    stale = create(
      :conversation,
      account: account,
      inbox: inbox,
      team: sales_team,
      assignee: agent_a,
      created_at: assigned_at,
      additional_attributes: { 'psr_sla_assigned_at' => assigned_at.iso8601 }
    )

    reassigned = described_class.new(inbox: inbox, now: now).perform

    expect(reassigned).to eq(1)
    expect(stale.reload.assignee_id).to eq(agent_c.id)
    expect(stale.additional_attributes['psr_sla_last_reason']).to eq('sla_3h_no_reply')
    expect(stale.additional_attributes['psr_sla_reassignment_count']).to eq(1)
  end

  it 'reassigns when the assigned agent becomes offline/inactive during 08:00-20:00 without replying' do
    now = tz.local(2026, 12, 16, 11, 30, 0)
    assigned_at = tz.local(2026, 12, 16, 10, 0, 0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      agent_a.id.to_s => 'offline',
      agent_b.id.to_s => 'online'
    )

    lead = create(
      :conversation,
      account: account,
      inbox: inbox,
      team: sales_team,
      assignee: agent_a,
      created_at: assigned_at,
      additional_attributes: { 'psr_sla_assigned_at' => assigned_at.iso8601 }
    )

    reassigned = described_class.new(inbox: inbox, now: now).perform

    expect(reassigned).to eq(1)
    expect(lead.reload.assignee_id).to eq(agent_b.id)
    expect(lead.additional_attributes['psr_sla_last_reason']).to eq('assignee_inactive')
  end

  it 'does not run outside the 08:00-20:00 business window' do
    now = tz.local(2026, 12, 16, 21, 0, 0)
    assigned_at = tz.local(2026, 12, 16, 10, 0, 0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      agent_a.id.to_s => 'online',
      agent_b.id.to_s => 'online'
    )

    lead = create(
      :conversation,
      account: account,
      inbox: inbox,
      team: sales_team,
      assignee: agent_a,
      created_at: assigned_at,
      additional_attributes: { 'psr_sla_assigned_at' => assigned_at.iso8601 }
    )

    expect(described_class.new(inbox: inbox, now: now).perform).to eq(0)
    expect(lead.reload.assignee_id).to eq(agent_a.id)
  end

  it 'never reassigns a reopened conversation when the assigned agent already replied before resolving' do
    assigned_at = tz.local(2026, 12, 14, 9, 0, 0)
    replied_at = tz.local(2026, 12, 14, 9, 10, 0)
    now = tz.local(2026, 12, 16, 14, 0, 0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      agent_a.id.to_s => 'offline',
      agent_b.id.to_s => 'online'
    )

    lead = create(
      :conversation,
      account: account,
      inbox: inbox,
      team: sales_team,
      assignee: agent_a,
      status: :resolved,
      created_at: assigned_at,
      first_reply_created_at: replied_at,
      additional_attributes: { 'psr_sla_assigned_at' => assigned_at.iso8601 }
    )
    create(:message, account: account, inbox: inbox, conversation: lead, message_type: :outgoing, sender: agent_a, created_at: replied_at)
    create(:message, account: account, inbox: inbox, conversation: lead, message_type: :incoming, sender: lead.contact, created_at: now - 4.hours)

    expect(lead.reload.status).to eq('open')
    expect(described_class.new(inbox: inbox, now: now).perform).to eq(0)
    expect(lead.reload.assignee_id).to eq(agent_a.id)
  end

  it 'reassigns a reopened conversation when the agent resolved it without ever replying' do
    assigned_at = tz.local(2026, 12, 16, 8, 30, 0)
    now = tz.local(2026, 12, 16, 12, 0, 0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      agent_a.id.to_s => 'online',
      agent_b.id.to_s => 'online'
    )

    lead = create(
      :conversation,
      account: account,
      inbox: inbox,
      team: sales_team,
      assignee: agent_a,
      status: :resolved,
      created_at: assigned_at,
      additional_attributes: { 'psr_sla_assigned_at' => assigned_at.iso8601 }
    )
    create(:message, account: account, inbox: inbox, conversation: lead, message_type: :incoming, sender: lead.contact, created_at: now - 10.minutes)

    expect(lead.reload.status).to eq('open')
    expect(described_class.new(inbox: inbox, now: now).perform).to eq(1)
    expect(lead.reload.assignee_id).to eq(agent_b.id)
    expect(lead.additional_attributes['psr_sla_last_reason']).to eq('sla_3h_no_reply')
  end
end
