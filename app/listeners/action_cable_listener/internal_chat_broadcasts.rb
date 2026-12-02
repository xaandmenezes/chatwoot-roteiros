module ActionCableListener::InternalChatBroadcasts
  def internal_chat_message_created(event)
    channel, message = event.data.values_at(:channel, :message)
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_MESSAGE_CREATED,
              message.push_event_data)
  end

  def internal_chat_message_updated(event)
    channel, message = event.data.values_at(:channel, :message)
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_MESSAGE_UPDATED,
              message.push_event_data)
  end

  def internal_chat_message_deleted(event)
    channel = event.data[:channel]
    payload = { id: event.data[:message_id], channel_id: channel.id, parent_id: event.data[:parent_id] }
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_MESSAGE_DELETED, payload)
  end

  def internal_chat_reaction_updated(event)
    channel, message = event.data.values_at(:channel, :message)
    reactions = message.reactions.reload.group_by(&:emoji).map do |emoji, group|
      user_ids = group.map(&:user_id)
      { emoji: emoji, count: user_ids.size, user_ids: user_ids }
    end
    payload = { message_id: message.id, channel_id: channel.id, reactions: reactions }
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_REACTION_UPDATED, payload)
  end

  def internal_chat_poll_updated(event)
    channel, poll = event.data.values_at(:channel, :poll)
    payload = { poll_id: poll.id, message_id: poll.internal_chat_message_id, channel_id: channel.id, poll: poll_broadcast_payload(poll) }
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_POLL_UPDATED, payload)
  end

  def internal_chat_channel_created(event)
    channel = event.data[:channel]
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_CHANNEL_CREATED,
              channel.push_event_data)
  end

  def internal_chat_channel_updated(event)
    channel = event.data[:channel]
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_CHANNEL_UPDATED,
              channel.push_event_data)
  end

  def internal_chat_channel_deleted(event)
    account, channel_data, recipient_tokens = event.data.values_at(:account, :channel_data, :recipient_tokens)
    return if account.blank?

    broadcast(account, Array(recipient_tokens).compact.uniq, Events::Types::INTERNAL_CHAT_CHANNEL_DELETED, channel_data)
  end

  def internal_chat_member_added(event)
    channel = event.data[:channel]
    payload = { channel_id: channel.id, user_ids: Array(event.data[:user_ids]) }
    broadcast(channel.account, internal_chat_channel_tokens(channel), Events::Types::INTERNAL_CHAT_MEMBER_ADDED, payload)
  end

  def internal_chat_member_removed(event)
    channel = event.data[:channel]
    tokens = (internal_chat_channel_tokens(channel) + [event.data[:removed_user_token]]).compact.uniq
    payload = { channel_id: channel.id, user_id: event.data[:user_id] }
    broadcast(channel.account, tokens, Events::Types::INTERNAL_CHAT_MEMBER_REMOVED, payload)
  end

  def internal_chat_typing(event)
    channel, user, is_typing = event.data.values_at(:channel, :user, :is_typing)
    tokens = internal_chat_channel_tokens(channel) - [user&.pubsub_token]
    payload = { channel_id: channel.id, user: user&.push_event_data, typing: is_typing, is_typing: is_typing }
    broadcast(channel.account, tokens, Events::Types::INTERNAL_CHAT_TYPING, payload)
  end

  private

  def broadcast_notification(event, event_name)
    notification, account, unread_count, count = extract_notification_and_account(event)
    tokens = [notification.user.pubsub_token]
    conversation = notification.primary_actor.is_a?(Conversation) ? notification.conversation : nil
    broadcast(account, tokens, event_name,
              { notification: notification.push_event_data, unread_count: unread_count, count: count },
              conversation: conversation)
  end

  def poll_broadcast_payload(poll)
    {
      id: poll.id,
      message_id: poll.internal_chat_message_id,
      question: poll.question,
      multiple_choice: poll.multiple_choice,
      public_results: poll.public_results,
      allow_revote: poll.allow_revote,
      expires_at: poll.expires_at,
      expired: poll.expired?,
      total_votes: poll.total_votes,
      options: poll.options.reload.map { |option| poll_option_broadcast_payload(poll, option) }
    }
  end

  def poll_option_broadcast_payload(poll, option)
    {
      id: option.id,
      text: option.text,
      position: option.position,
      votes_count: option.votes_count,
      voter_ids: poll.public_results? ? option.votes.pluck(:user_id) : []
    }
  end

  def internal_chat_channel_tokens(channel)
    if channel.public_channel?
      channel.account.users.pluck(:pubsub_token).compact.uniq
    else
      channel.users.pluck(:pubsub_token).compact.uniq
    end
  end
end
