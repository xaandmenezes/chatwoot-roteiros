class InternalChat::NotificationService
  pattr_initialize [:message!, :mentioned_user_ids]

  def perform
    notified_ids = notify_mentioned_users
    notify_dm_recipients(notified_ids) if message.channel.direct_message?
  end

  private

  def notify_mentioned_users
    recipient_ids = eligible_mention_recipient_ids
    return [] if recipient_ids.empty?

    User.where(id: recipient_ids).find_each do |recipient|
      create_notification(recipient, 'internal_chat_mention')
    end
    recipient_ids
  end

  def notify_dm_recipients(already_notified_ids)
    excluded_ids = (already_notified_ids + [message.sender_id]).compact
    recipient_ids = message.channel.members
                           .where(muted: false)
                           .where.not(user_id: excluded_ids)
                           .pluck(:user_id)
    return if recipient_ids.empty?

    User.where(id: recipient_ids).find_each do |recipient|
      create_notification(recipient, 'internal_chat_new_message')
    end
  end

  def eligible_mention_recipient_ids
    candidate_ids = Array(mentioned_user_ids).map(&:to_i).uniq - [message.sender_id]
    return [] if candidate_ids.empty?

    muted_ids = message.channel.members.where(user_id: candidate_ids, muted: true).pluck(:user_id)
    allowed_mention_ids(candidate_ids) - muted_ids
  end

  def allowed_mention_ids(candidate_ids)
    if message.channel.public_channel?
      message.account.account_users.where(user_id: candidate_ids).pluck(:user_id)
    else
      message.channel.members.where(user_id: candidate_ids).pluck(:user_id)
    end
  end

  def create_notification(recipient, notification_type)
    NotificationBuilder.new(
      notification_type: notification_type,
      user: recipient,
      account: message.account,
      primary_actor: message.channel,
      secondary_actor: message
    ).perform
  end
end
