require 'rails_helper'

RSpec.describe AutoAssignment::PilotAssignmentService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:first_agent) { create(:user, account: account, role: :agent) }
  let(:second_agent) { create(:user, account: account, role: :agent) }
  let(:offline_agent) { create(:user, account: account, role: :agent) }
  let(:calls_only) { create(:user, account: account, role: :agent) }
  let(:outside_agent) { create(:user, account: account, role: :agent) }
  let(:start_at) { 14.days.ago.change(usec: 0) }
  let(:available_users) do
    {
      first_agent.id.to_s => 'online',
      second_agent.id.to_s => 'online',
      offline_agent.id.to_s => 'offline',
      calls_only.id.to_s => 'online',
      outside_agent.id.to_s => 'online'
    }
  end

  around do |example|
    with_modified_env(
      PSR_RESTRICTED_INBOX_ID: inbox.id.to_s,
      PSR_RANDOM_ASSIGNMENT_START_AT: start_at.iso8601,
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_GROUPS_INBOX_ENABLED: 'false'
    ) { example.run }
  end

  before do
    inbox.update!(enable_auto_assignment: true)
    [first_agent, second_agent, offline_agent, calls_only].each { |user| create(:inbox_member, inbox: inbox, user: user) }
    calls_only.account_users.find_by!(account: account).update!(accepts_conversations: false, accepts_calls: true)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(available_users)
    allow(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox)
  end

  it 'submits a new direct conversation to the job and uses the pilot selector for a legacy inbox' do
    inbox.account.disable_features!('assignment_v2')
    expect(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox).once.with(inbox.id)
    conversation = create(:conversation, account: account, inbox: inbox)

    expect(conversation.assignee).to be_nil
    AutoAssignment::AssignmentJob.perform_now(inbox_id: inbox.id)
    expect(conversation.reload.assignee_id).to be_in([first_agent.id, second_agent.id])
  end

  it 'keeps online-only assignment with the V2 rate limit' do
    inbox.account.reload.enable_features!('assignment_v2')
    expect(inbox).to be_auto_assignment_v2_enabled

    rate_limiter = instance_double(AutoAssignment::RateLimiter, within_limit?: false)
    allow(AutoAssignment::RateLimiter).to receive(:new).and_call_original
    allow(AutoAssignment::RateLimiter).to receive(:new).with(inbox: inbox, agent: first_agent).and_return(rate_limiter)

    conversation = create(:conversation, account: account, inbox: inbox)
    expect(described_class.new(inbox: inbox).perform_bulk_assignment).to eq(1)
    expect(conversation.reload.assignee).to eq(second_agent)
  end

  it 'distributes equally among eligible online agents based on open conversation load' do
    first = create(:conversation, account: account, inbox: inbox)
    second = create(:conversation, account: account, inbox: inbox)
    service = described_class.new(inbox: inbox)

    expect(service.perform_bulk_assignment).to eq(2)
    expect([first.reload.assignee, second.reload.assignee]).to contain_exactly(first_agent, second_agent)
  end

  it 'assigns the oldest eligible waiting conversation after agents return, even beyond the native age limit' do
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return({})
    old = create(:conversation, account: account, inbox: inbox, created_at: 8.days.ago)
    newer = create(:conversation, account: account, inbox: inbox, created_at: 2.days.ago)
    pre_pilot = create(:conversation, account: account, inbox: inbox, created_at: 15.days.ago)
    service = described_class.new(inbox: inbox)

    expect(service.perform_bulk_assignment).to eq(0)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(first_agent.id.to_s => 'online')

    expect(service.perform_bulk_assignment(limit: 1)).to eq(1)
    expect(old.reload.assignee).to eq(first_agent)
    expect([newer.reload.assignee_id, pre_pilot.reload.assignee_id]).to eq([nil, nil])
  end

  it 'keeps a confirmed WhatsApp group out of the queue even with the group menu disabled' do
    contact = create(:contact, account: account, identifier: '123456789@g.us')
    binding = create(:contact_inbox, contact: contact, inbox: inbox, source_id: contact.identifier)
    group = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: binding)
    direct = create(:conversation, account: account, inbox: inbox)
    expect(described_class.new(inbox: inbox).perform_bulk_assignment).to eq(1)
    expect(group.reload.assignee_id).to be_nil
    expect(direct.reload.assignee_id).to be_in([first_agent.id, second_agent.id])
  end

  it 'respects teams and does not let an unavailable team at the head starve the queue' do
    offline_team = create(:team, account: account, allow_auto_assign: true)
    create(:team_member, team: offline_team, user: offline_agent)
    online_team = create(:team, account: account, allow_auto_assign: true)
    create(:team_member, team: online_team, user: second_agent)
    waiting = create(:conversation, account: account, inbox: inbox, team: offline_team, created_at: 3.days.ago)
    eligible = create(:conversation, account: account, inbox: inbox, team: online_team)
    expect(described_class.new(inbox: inbox).perform_bulk_assignment(limit: 1)).to eq(1)
    expect(waiting.reload.assignee_id).to be_nil
    expect(eligible.reload.assignee).to eq(second_agent)
  end

  it 'cannot overwrite a transfer that commits after the candidate is picked' do
    conversation = create(:conversation, account: account, inbox: inbox)
    service = described_class.new(inbox: inbox)
    allow(service).to receive(:sample_agent) do
      conversation.update!(assignee: second_agent)
      first_agent
    end

    expect(service.perform_bulk_assignment).to eq(0)
    expect(conversation.reload.assignee).to eq(second_agent)
  end

  it 'keeps an existing owner when a conversation reopens or changes team' do
    conversation = create(:conversation, account: account, inbox: inbox, status: :resolved, assignee: offline_agent)
    conversation.update!(status: :open, team: create(:team, account: account, allow_auto_assign: true))

    expect(described_class.new(inbox: inbox).perform_bulk_assignment).to eq(0)
    expect(conversation.reload.assignee).to eq(offline_agent)
  end

  it 'does not run without an explicit start time' do
    conversation = create(:conversation, account: account, inbox: inbox)

    with_modified_env(PSR_RANDOM_ASSIGNMENT_START_AT: nil) do
      expect(described_class.new(inbox: inbox).perform_bulk_assignment).to eq(0)
    end
    expect(conversation.reload.assignee_id).to be_nil
  end

  context 'when PSR_RANDOM_ASSIGNMENT_INBOX_ID is configured without PSR_RESTRICTED_INBOX_ID' do
    around do |example|
      with_modified_env(
        PSR_RANDOM_ASSIGNMENT_INBOX_ID: inbox.id.to_s,
        PSR_RESTRICTED_INBOX_ID: nil
      ) { example.run }
    end

    it 'assigns direct conversations randomly while skipping groups and pre-cutoff items' do
      contact = create(:contact, account: account, identifier: '123456789@g.us')
      binding = create(:contact_inbox, contact: contact, inbox: inbox, source_id: contact.identifier)
      group = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: binding)
      waiting_direct = create(:conversation, account: account, inbox: inbox, created_at: 15.days.ago)

      expect(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox).with(inbox.id).once
      direct = create(:conversation, account: account, inbox: inbox)

      AutoAssignment::AssignmentJob.perform_now(inbox_id: inbox.id)
      expect(direct.reload.assignee_id).to be_in([first_agent.id, second_agent.id])
      expect(group.reload.assignee_id).to be_nil
      expect(waiting_direct.reload.assignee_id).to be_nil
    end

    it 'keeps native Chatwoot visibility for all inbox members' do
      expect(Conversations::AssignmentAccess.enabled?(inbox)).to be(false)

      assigned_to_first = create(:conversation, account: account, inbox: inbox, assignee: first_agent)
      unassigned_direct = create(:conversation, account: account, inbox: inbox, created_at: 15.days.ago)
      visible_ids = Conversations::PermissionFilterService.new(account.conversations, second_agent, account).perform.pluck(:id)

      expect(visible_ids).to include(assigned_to_first.id, unassigned_direct.id)
      expect(ConversationPolicy.new({ user: second_agent, account: account }, assigned_to_first).show?).to be(true)
      expect(ConversationPolicy.new({ user: second_agent, account: account }, unassigned_direct).show?).to be(true)
      expect(ConversationPolicy.new({ user: outside_agent, account: account }, assigned_to_first).show?).to be(false)
    end

    it 'wakes random assignment for newly available agents' do
      expect(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox).with(inbox.id).once

      described_class.wake_for_user(account_id: account.id, user_id: first_agent.id)
    end

    it 'does not fall back to PSR_RESTRICTED_INBOX_ID when PSR_RANDOM_ASSIGNMENT_INBOX_ID is explicitly invalid' do
      with_modified_env(PSR_RANDOM_ASSIGNMENT_INBOX_ID: 'invalid', PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(described_class.inbox_id).to be_nil
        expect(described_class.enabled?(inbox)).to be(false)
      end
    end
  end

  describe 'only_new_leads fair round-robin and priority' do
    let(:sales_team) { create(:team, account: account, allow_auto_assign: true) }
    let(:policy) { create(:assignment_policy, account: account, exclude_older_than_hours: 72, fair_distribution_limit: 50) }

    before do
      account.enable_features!(:assignment_v2)
      create(:inbox_assignment_policy, inbox: inbox, assignment_policy: policy)
      create(:team_member, team: sales_team, user: first_agent)
      create(:team_member, team: sales_team, user: second_agent)
      account.account_users.find_by!(user: first_agent).update!(only_new_leads: true)
      5.times { create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: second_agent, created_at: 2.days.ago) }
    end

    it 'prioritizes new leads, skips stale/outbound-only chats, and splits new leads round-robin despite unequal open counts' do
      stale = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                    created_at: 10.days.ago, last_activity_at: 5.days.ago)
      create(:message, account: account, conversation: stale, message_type: :incoming, created_at: 5.days.ago)

      outbound_only = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                            created_at: 1.day.ago, last_activity_at: 1.day.ago)
      create(:message, account: account, conversation: outbound_only, message_type: :outgoing, created_at: 1.day.ago)

      lead_one = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                       created_at: 10.minutes.ago, last_activity_at: 10.minutes.ago)
      create(:message, account: account, conversation: lead_one, message_type: :incoming, created_at: 10.minutes.ago)

      lead_two = create(:conversation, account: account, inbox: inbox, team: sales_team, assignee: nil,
                                       created_at: 5.minutes.ago, last_activity_at: 5.minutes.ago)
      create(:message, account: account, conversation: lead_two, message_type: :incoming, created_at: 5.minutes.ago)

      assigned = described_class.new(inbox: inbox).perform_bulk_assignment(limit: 10)

      expect(assigned).to eq(2)
      expect([lead_one.reload.assignee, lead_two.reload.assignee]).to contain_exactly(first_agent, second_agent)
      expect(stale.reload.assignee).to be_nil
      expect(outbound_only.reload.assignee).to be_nil
    end
  end
end
