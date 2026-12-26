require 'rails_helper'

RSpec.describe Conversation do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:sales_team) { create(:team, account: account, name: 'vendas', allow_auto_assign: true) }
  let(:original_agent) { create(:user, account: account, role: :agent, auto_offline: false) }
  let(:replacement_agent) { create(:user, account: account, role: :agent, auto_offline: false) }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox) }

  before do
    inbox.update!(enable_auto_assignment: true)
    create(:inbox_member, inbox: inbox, user: original_agent)
    create(:inbox_member, inbox: inbox, user: replacement_agent)
    create(:team_member, team: sales_team, user: original_agent)
    create(:team_member, team: sales_team, user: replacement_agent)
    allow(OnlineStatusTracker).to receive(:get_available_users).and_return(
      original_agent.id.to_s => 'offline',
      replacement_agent.id.to_s => 'online'
    )
  end

  describe 'keeping the original salesperson on reopen' do
    it 'reopens the same resolved conversation and keeps the original agent even when offline (legacy V1)' do
      conversation = create(
        :conversation,
        account: account,
        inbox: inbox,
        contact: contact,
        contact_inbox: contact_inbox,
        team: sales_team,
        assignee: original_agent,
        status: :resolved
      )

      reused = ConversationBuilder.new(contact_inbox: contact_inbox, params: {}).perform
      expect(reused.id).to eq(conversation.id)

      create(:message, account: account, inbox: inbox, conversation: reused, message_type: :incoming, sender: contact)

      expect(conversation.reload).to have_attributes(status: 'open', assignee_id: original_agent.id)
    end

    it 'keeps the original offline agent on reopen in pilot assignment mode' do
      with_modified_env(
        PSR_RESTRICTED_INBOX_ID: inbox.id.to_s,
        PSR_RANDOM_ASSIGNMENT_START_AT: 7.days.ago.iso8601,
        RYZE_INBOX_ID: inbox.id.to_s,
        RYZE_GROUPS_INBOX_ENABLED: 'false'
      ) do
        conversation = create(
          :conversation,
          account: account,
          inbox: inbox,
          contact: contact,
          contact_inbox: contact_inbox,
          team: sales_team,
          assignee: original_agent,
          status: :resolved
        )

        create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, sender: contact)
        AutoAssignment::PilotAssignmentService.new(inbox: inbox).perform_bulk_assignment

        expect(conversation.reload).to have_attributes(status: 'open', assignee_id: original_agent.id)
      end
    end
  end

  describe 'releasing a removed inbox member on reopen' do
    it 'clears the removed assignee and routes to an online agent in assignment V2' do
      account.enable_features!('assignment_v2')
      inbox.reload
      conversation = create(
        :conversation,
        account: account,
        inbox: inbox,
        contact: contact,
        contact_inbox: contact_inbox,
        team: sales_team,
        assignee: original_agent,
        status: :resolved
      )

      inbox.inbox_members.where(user_id: original_agent.id).destroy_all

      allow(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, sender: contact)

      expect(conversation.reload).to have_attributes(status: 'open', assignee_id: nil)
      expect(AutoAssignment::AssignmentJob).to have_received(:enqueue_for_inbox).with(inbox.id)

      assigned = AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment
      expect(assigned).to eq(1)
      expect(conversation.reload.assignee_id).to eq(replacement_agent.id)
    end

    it 'clears the removed assignee and routes to an online agent in pilot mode' do
      with_modified_env(
        PSR_RESTRICTED_INBOX_ID: inbox.id.to_s,
        PSR_RANDOM_ASSIGNMENT_START_AT: 7.days.ago.iso8601,
        RYZE_INBOX_ID: inbox.id.to_s,
        RYZE_GROUPS_INBOX_ENABLED: 'false'
      ) do
        conversation = create(
          :conversation,
          account: account,
          inbox: inbox,
          contact: contact,
          contact_inbox: contact_inbox,
          team: sales_team,
          assignee: original_agent,
          status: :resolved
        )

        inbox.inbox_members.where(user_id: original_agent.id).destroy_all

        allow(AutoAssignment::AssignmentJob).to receive(:enqueue_for_inbox)
        create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, sender: contact)

        expect(conversation.reload).to have_attributes(status: 'open', assignee_id: nil)
        expect(AutoAssignment::AssignmentJob).to have_received(:enqueue_for_inbox).with(inbox.id)

        assigned = AutoAssignment::PilotAssignmentService.new(inbox: inbox).perform_bulk_assignment
        expect(assigned).to eq(1)
        expect(conversation.reload.assignee_id).to eq(replacement_agent.id)
      end
    end

    it 'leaves the conversation unassigned in legacy V1 when the original agent was removed and nobody is online' do
      allow(OnlineStatusTracker).to receive(:get_available_users).and_return({})
      conversation = create(
        :conversation,
        account: account,
        inbox: inbox,
        contact: contact,
        contact_inbox: contact_inbox,
        team: sales_team,
        assignee: original_agent,
        status: :resolved
      )

      inbox.inbox_members.where(user_id: original_agent.id).destroy_all
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, sender: contact)

      expect(conversation.reload).to have_attributes(status: 'open', assignee_id: nil)
    end
  end
end
