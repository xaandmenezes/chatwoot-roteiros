module InternalChat::Serializers
  extend ActiveSupport::Concern

  private

  def category_json(category)
    {
      id: category.id,
      account_id: category.account_id,
      name: category.name,
      position: category.position,
      created_at: category.created_at,
      updated_at: category.updated_at
    }
  end

  def channel_json(channel)
    membership = channel.membership_for(Current.user)
    {
      id: channel.id,
      uuid: channel.uuid,
      account_id: channel.account_id,
      category_id: channel.category_id,
      name: channel.name,
      description: channel.description,
      channel_type: channel.channel_type,
      status: channel.status,
      created_by_id: channel.created_by_id,
      last_activity_at: channel.last_activity_at,
      messages_count: channel.messages_count,
      unread_count: channel.unread_count_for(Current.user),
      is_member: membership.present?,
      muted: membership&.muted || false,
      favorited: membership&.favorited || false,
      hidden: membership&.hidden || false,
      membership: membership_json(membership),
      members: channel.members.includes(:user).map { |member| member_json(member) }
    }
  end

  def membership_json(membership)
    return nil if membership.blank?

    {
      id: membership.id,
      role: membership.role,
      muted: membership.muted,
      last_read_at: membership.last_read_at,
      favorited: membership.favorited,
      hidden: membership.hidden
    }
  end

  def member_json(member)
    {
      id: member.id,
      user_id: member.user_id,
      role: member.role,
      muted: member.muted,
      favorited: member.favorited,
      last_read_at: member.last_read_at,
      user: member.user&.push_event_data
    }
  end

  def message_json(message, conversation_mentions: nil)
    mentions = conversation_mentions.nil? ? resolve_message_conversation_mentions(message) : conversation_mentions
    {
      id: message.id,
      channel_id: message.internal_chat_channel_id,
      account_id: message.account_id,
      content: message.content,
      content_type: message.content_type,
      content_attributes: message.content_attributes,
      parent_id: message.parent_id,
      replies_count: message.replies_count,
      echo_id: message.echo_id,
      created_at: message.created_at,
      updated_at: message.updated_at,
      sender: message.sender&.push_event_data,
      attachments: message.attachments.map(&:push_event_data),
      reactions: reactions_json(message.reactions),
      poll: message.poll.present? ? poll_json(message.poll) : nil,
      conversation_mentions: mentions
    }
  end

  def reactions_json(reactions)
    reactions.group_by(&:emoji).map do |emoji, group|
      user_ids = group.map(&:user_id)
      {
        emoji: emoji,
        count: user_ids.size,
        user_ids: user_ids,
        reacted_by_me: user_ids.include?(Current.user&.id),
        reacted_by_current_user: user_ids.include?(Current.user&.id)
      }
    end
  end

  def poll_json(poll)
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
      user_voted_option_ids: poll.user_voted_option_ids(Current.user),
      options: poll.options.map { |option| poll_option_json(poll, option) }
    }
  end

  def poll_option_json(poll, option)
    {
      id: option.id,
      text: option.text,
      position: option.position,
      votes_count: option.votes_count,
      voter_ids: poll.public_results? ? option.votes.map(&:user_id) : []
    }
  end

  def draft_json(draft)
    {
      id: draft.id,
      account_id: draft.account_id,
      channel_id: draft.internal_chat_channel_id,
      user_id: draft.user_id,
      content: draft.content,
      parent_id: draft.parent_id,
      updated_at: draft.updated_at
    }
  end

  def resolve_message_conversation_mentions(message)
    display_ids = message.content_attributes['conversation_mention_ids']
    display_ids = InternalChat::ConversationMentionService.extract_display_ids(message.content) if display_ids.nil?
    return [] if display_ids.blank?

    conversation_mention_service.resolve(display_ids)
  end

  def conversation_mention_service
    @conversation_mention_service ||= InternalChat::ConversationMentionService.new(
      account: Current.account,
      user: Current.user,
      account_user: Current.account_user
    )
  end
end
