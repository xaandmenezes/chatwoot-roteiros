class ActionCableBroadcastJob < ApplicationJob
  queue_as :critical
  include Events::Types

  CONVERSATION_UPDATE_EVENTS = [
    CONVERSATION_READ,
    CONVERSATION_UPDATED,
    TEAM_CHANGED,
    ASSIGNEE_CHANGED,
    CONVERSATION_STATUS_CHANGED
  ].freeze

  # widget_members are web widget sessions. They get widget_data, or the widget payload of a refreshed conversation.
  def perform(members, event_name, data, **audiences)
    widget_members = audiences.fetch(:widget_members, [])
    members = authorized_tokens(members, data[:account_id], audiences) if audiences[:restricted_conversation_id]
    return if members.blank? && widget_members.blank?

    conversation = latest_conversation(event_name, data)
    broadcast_data = conversation ? refreshed_data(conversation, event_name, data) : data
    broadcast_to_account_members(members, event_name, broadcast_data)
    broadcast_to_members(widget_members, event_name, conversation ? refreshed_widget_data(conversation, data) : audiences[:widget_data])
  end

  private

  def authorized_tokens(members, account_id, audiences)
    conversation = Conversation.find_by(id: audiences.fetch(:restricted_conversation_id), account_id: account_id)
    return [] unless conversation

    # A transfer may commit between enqueue and delivery.
    recipients_relation = restricted_recipients_for(conversation)
    return members unless recipients_relation

    recipients = recipients_relation.where(pubsub_token: members).pluck(:pubsub_token)
    members & (recipients + audiences.fetch(:contact_tokens, []))
  end

  def restricted_recipients_for(conversation)
    if Conversations::AssignmentAccess.enabled?(conversation.inbox_id)
      Conversations::AssignmentRecipients.users(conversation)
    elsif Conversations::TeamVisibility.enabled?(conversation.inbox)
      Conversations::TeamVisibility.recipients(conversation)
    end
  end

  # Ensures that only the latest available data is sent to prevent UI issues
  # caused by out-of-order events during high-traffic periods. This prevents
  # the conversation job from processing outdated data.
  def latest_conversation(event_name, data)
    return unless CONVERSATION_UPDATE_EVENTS.include?(event_name)

    Account.find(data[:account_id]).conversations.find_by!(display_id: data[:id])
  end

  def refreshed_data(conversation, event_name, data)
    broadcast_data = conversation.push_event_data.merge(account_id: data[:account_id])
    broadcast_data.delete(:whatsapp_group) unless data.key?(:whatsapp_group)
    if event_name == ASSIGNEE_CHANGED
      # Keep the original assignment together even when the conversation is
      # refreshed. The dashboard checks its identity against the current owner.
      # Other events omit this field so unrelated updates cannot overwrite it.
      broadcast_data[:assignment] = {
        automatic: data[:automatic_assignment] == true,
        assignee_id: data.dig(:meta, :assignee, :id),
        assignee_type: data.dig(:meta, :assignee_type),
        updated_at: data[:updated_at]
      }
    end
    broadcast_data
  end

  def refreshed_widget_data(conversation, data)
    conversation.widget_push_event_data.merge(account_id: data[:account_id])
  end

  def broadcast_to_account_members(members, event_name, broadcast_data)
    return if members.blank?

    restricted = restricted_tokens_for(members, broadcast_data)
    return broadcast_to_members(members, event_name, broadcast_data) if restricted.empty?

    restricted_members, unrestricted_members = members.partition { |token| restricted.include?(token) }
    broadcast_to_members(unrestricted_members, event_name, broadcast_data) if unrestricted_members.any?
    broadcast_to_members(restricted_members, event_name, Contacts::PiiRedactor.redact_event_payload(event_name, broadcast_data))
  end

  def restricted_tokens_for(members, broadcast_data)
    return Set.new unless broadcast_data.is_a?(Hash)

    account_id = broadcast_data[:account_id] || broadcast_data['account_id']
    Contacts::PiiVisibility.restricted_pubsub_tokens(tokens: members, account_id: account_id)
  end

  def broadcast_to_members(members, event_name, broadcast_data)
    members.each do |member|
      ActionCable.server.broadcast(
        member,
        {
          event: event_name,
          data: broadcast_data
        }
      )
    end
  end
end
