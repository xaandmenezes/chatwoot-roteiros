require 'rails_helper'

RSpec.describe ActionCableListener::ScheduledMessageBroadcasts do
  let(:listener) { ActionCableListener.instance }
  let!(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let!(:inbox) { create(:inbox, account: account) }
  let!(:agent) { create(:user, account: account, role: :agent) }
  let!(:outside_agent) { create(:user, account: account, role: :agent) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let!(:scheduled_message) { create(:scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent) }
  let!(:recurring_message) { create(:recurring_scheduled_message, account: account, inbox: inbox, conversation: conversation, author: agent) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
    Current.user = nil
    Current.account = nil
  end

  describe '#scheduled_message_created' do
    it 'broadcasts push_event_data to inbox members and account admins only' do
      event = Events::Base.new(Events::Types::SCHEDULED_MESSAGE_CREATED, Time.current,
                               scheduled_message: scheduled_message, conversation: conversation)

      expect(ActionCableBroadcastJob).to receive(:perform_later).with(
        a_collection_containing_exactly(agent.pubsub_token, admin.pubsub_token),
        'scheduled_message.created',
        scheduled_message.push_event_data.merge(account_id: account.id)
      )

      listener.scheduled_message_created(event)
    end
  end

  describe '#scheduled_message_updated' do
    it 'broadcasts updated scheduled message to inbox members and account admins' do
      event = Events::Base.new(Events::Types::SCHEDULED_MESSAGE_UPDATED, Time.current,
                               scheduled_message: scheduled_message, conversation: conversation)

      expect(ActionCableBroadcastJob).to receive(:perform_later).with(
        a_collection_containing_exactly(agent.pubsub_token, admin.pubsub_token),
        'scheduled_message.updated',
        scheduled_message.push_event_data.merge(account_id: account.id)
      )

      listener.scheduled_message_updated(event)
    end

    it 'restricts delivery to carteira recipients when PSR_RESTRICTED_INBOX_ID matches' do
      unassigned_member = create(:user, account: account, role: :agent)
      supervisor = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: inbox, user: unassigned_member)
      create(:inbox_member, inbox: inbox, user: supervisor, supervisor: true)
      event = Events::Base.new(Events::Types::SCHEDULED_MESSAGE_UPDATED, Time.current,
                               scheduled_message: scheduled_message, conversation: conversation)
      delivered_tokens = []
      allow(ActionCable.server).to receive(:broadcast) { |token, _payload| delivered_tokens << token }

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        perform_enqueued_jobs { listener.scheduled_message_updated(event) }
      end

      expect(delivered_tokens).to contain_exactly(agent.pubsub_token, supervisor.pubsub_token, admin.pubsub_token)
      expect(delivered_tokens).not_to include(unassigned_member.pubsub_token, outside_agent.pubsub_token, conversation.contact_inbox.pubsub_token)
    end
  end

  describe '#scheduled_message_deleted' do
    it 'broadcasts deletion payload with id, display conversation_id, and account_id' do
      deleted_data = { id: scheduled_message.id, scheduled_message_id: scheduled_message.id, conversation_id: conversation.display_id }
      event = Events::Base.new(Events::Types::SCHEDULED_MESSAGE_DELETED, Time.current,
                               scheduled_message_data: deleted_data, conversation: conversation)

      expect(ActionCableBroadcastJob).to receive(:perform_later).with(
        a_collection_containing_exactly(agent.pubsub_token, admin.pubsub_token),
        'scheduled_message.deleted',
        deleted_data.merge(account_id: account.id)
      )

      listener.scheduled_message_deleted(event)
    end
  end

  describe '#recurring_scheduled_message_created' do
    it 'broadcasts recurring push_event_data to inbox members and admins only' do
      event = Events::Base.new(Events::Types::RECURRING_SCHEDULED_MESSAGE_CREATED, Time.current,
                               recurring_scheduled_message: recurring_message, conversation: conversation)

      expect(ActionCableBroadcastJob).to receive(:perform_later).with(
        a_collection_containing_exactly(agent.pubsub_token, admin.pubsub_token),
        'recurring_scheduled_message.created',
        recurring_message.push_event_data.merge(account_id: account.id)
      )

      listener.recurring_scheduled_message_created(event)
    end
  end

  describe '#recurring_scheduled_message_updated' do
    it 'broadcasts recurring updates with restricted_conversation_id on restricted inboxes' do
      event = Events::Base.new(Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, Time.current,
                               recurring_scheduled_message: recurring_message, conversation: conversation)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        expect(ActionCableBroadcastJob).to receive(:perform_later).with(
          a_collection_containing_exactly(agent.pubsub_token, admin.pubsub_token),
          'recurring_scheduled_message.updated',
          recurring_message.push_event_data.merge(account_id: account.id),
          restricted_conversation_id: conversation.id
        )

        listener.recurring_scheduled_message_updated(event)
      end
    end
  end
end
