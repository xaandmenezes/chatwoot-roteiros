class InternalChat::PollVoteService
  class VoteError < StandardError; end

  pattr_initialize [:poll!, :user!]

  def vote(option_ids)
    selected_ids = Array(option_ids).map(&:to_i).uniq
    validate_vote!(selected_ids)

    ActiveRecord::Base.transaction do
      sync_user_votes!(selected_ids)
    end

    poll.options.reload
    dispatch_poll_updated
    poll
  end

  def withdraw(option_id: nil)
    raise VoteError, I18n.t('errors.internal_chat.poll_expired') if poll.expired?
    raise VoteError, I18n.t('errors.internal_chat.poll_revote_not_allowed') unless poll.allow_revote?

    ActiveRecord::Base.transaction do
      votes = poll.votes.where(user_id: user.id)
      votes = votes.where(internal_chat_poll_option_id: option_id.to_i) if option_id.present?
      votes.destroy_all
    end

    poll.options.reload
    dispatch_poll_updated
    poll
  end

  private

  def validate_vote!(selected_ids)
    raise VoteError, I18n.t('errors.internal_chat.poll_expired') if poll.expired?
    raise VoteError, I18n.t('errors.internal_chat.poll_option_required') if selected_ids.empty?
    raise VoteError, I18n.t('errors.internal_chat.poll_single_choice') if !poll.multiple_choice? && selected_ids.size > 1

    valid_ids = poll.options.where(id: selected_ids).pluck(:id)
    raise VoteError, I18n.t('errors.internal_chat.poll_invalid_option') if valid_ids.size != selected_ids.size
  end

  def sync_user_votes!(selected_ids)
    existing_votes = poll.votes.where(user_id: user.id)
    raise VoteError, I18n.t('errors.internal_chat.poll_revote_not_allowed') if existing_votes.exists? && !poll.allow_revote?

    existing_votes.where.not(internal_chat_poll_option_id: selected_ids).destroy_all
    selected_ids.each do |option_id|
      InternalChat::PollVote.find_or_create_by!(internal_chat_poll_option_id: option_id, user_id: user.id)
    end
  end

  def dispatch_poll_updated
    Rails.configuration.dispatcher.dispatch(
      Events::Types::INTERNAL_CHAT_POLL_UPDATED,
      Time.zone.now,
      poll: poll,
      channel: poll.message.channel
    )
  end
end
