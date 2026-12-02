module InternalChat::MessageSerializers
  extend ActiveSupport::Concern

  private

  def message_json(message, conversation_mentions: nil)
    mentions = conversation_mentions.nil? ? resolve_message_conversation_mentions(message) : conversation_mentions
    message.push_event_data.merge(
      attachments: message.attachments.map(&:push_event_data),
      reactions: reactions_json(message.reactions),
      poll: message.poll.present? ? poll_json(message.poll) : nil,
      conversation_mentions: mentions
    )
  end

  def reactions_json(reactions)
    reactions.group_by(&:emoji).map do |emoji, group|
      user_ids = group.map(&:user_id)
      reacted = user_ids.include?(Current.user&.id)
      {
        emoji: emoji,
        count: user_ids.size,
        user_ids: user_ids,
        reacted_by_me: reacted,
        reacted_by_current_user: reacted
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
