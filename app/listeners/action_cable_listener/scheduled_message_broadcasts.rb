module ActionCableListener::ScheduledMessageBroadcasts
  include Events::Types

  def scheduled_message_created(event)
    broadcast_scheduled_message_event(event, SCHEDULED_MESSAGE_CREATED)
  end

  def scheduled_message_updated(event)
    broadcast_scheduled_message_event(event, SCHEDULED_MESSAGE_UPDATED)
  end

  def scheduled_message_deleted(event)
    conversation = event.data[:conversation]
    payload = event.data[:scheduled_message_data]
    return if conversation.blank? || payload.blank?

    broadcast(
      conversation.account,
      inbox_user_tokens(conversation),
      SCHEDULED_MESSAGE_DELETED,
      payload,
      conversation: conversation
    )
  end

  def recurring_scheduled_message_created(event)
    broadcast_recurring_scheduled_message_event(event, RECURRING_SCHEDULED_MESSAGE_CREATED)
  end

  def recurring_scheduled_message_updated(event)
    broadcast_recurring_scheduled_message_event(event, RECURRING_SCHEDULED_MESSAGE_UPDATED)
  end

  private

  def broadcast_scheduled_message_event(event, event_name)
    scheduled_message = event.data[:scheduled_message]
    conversation = event.data[:conversation] || scheduled_message&.conversation
    return if scheduled_message.blank? || conversation.blank?

    broadcast(
      conversation.account,
      inbox_user_tokens(conversation),
      event_name,
      scheduled_message.push_event_data,
      conversation: conversation
    )
  end

  def broadcast_recurring_scheduled_message_event(event, event_name)
    recurring = event.data[:recurring_scheduled_message]
    conversation = event.data[:conversation] || recurring&.conversation
    return if recurring.blank? || conversation.blank?

    broadcast(
      conversation.account,
      inbox_user_tokens(conversation),
      event_name,
      recurring.push_event_data,
      conversation: conversation
    )
  end
end
