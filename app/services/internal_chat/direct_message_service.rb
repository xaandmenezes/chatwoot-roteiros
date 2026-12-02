class InternalChat::DirectMessageService
  pattr_initialize [:account!, :user!, :user_ids!]

  def perform
    participant_ids = validated_participant_ids
    existing = find_existing_dm(participant_ids)
    if existing.present?
      unhide_for_current_user(existing)
      return existing
    end

    create_dm_channel(participant_ids)
  end

  private

  def validated_participant_ids
    target_ids = Array(user_ids).map(&:to_i).uniq - [user.id]
    raise ActiveRecord::RecordNotFound, I18n.t('errors.internal_chat.dm_target_required') if target_ids.empty?

    valid_ids = account.account_users.where(user_id: target_ids).pluck(:user_id)
    raise ActiveRecord::RecordNotFound, I18n.t('errors.internal_chat.invalid_dm_participants') if valid_ids.size != target_ids.size

    ([user.id] + valid_ids).uniq.sort
  end

  def find_existing_dm(participant_ids)
    candidate_ids = InternalChat::ChannelMember
                    .where(user_id: user.id)
                    .select(:internal_chat_channel_id)

    account.internal_chat_channels
           .direct_message
           .where(id: candidate_ids)
           .includes(:members)
           .find { |channel| channel.members.map(&:user_id).sort == participant_ids }
  end

  def unhide_for_current_user(channel)
    membership = channel.membership_for(user)
    membership.update!(hidden: false) if membership&.hidden?
  end

  def create_dm_channel(participant_ids)
    channel = nil
    ActiveRecord::Base.transaction do
      channel = account.internal_chat_channels.create!(
        channel_type: :direct_message,
        created_by: user,
        last_activity_at: Time.current
      )
      participant_ids.each do |participant_id|
        channel.members.create!(user_id: participant_id, role: :member, last_read_at: Time.current)
      end
    end
    dispatch_channel_created(channel)
    channel
  end

  def dispatch_channel_created(channel)
    Rails.configuration.dispatcher.dispatch(
      Events::Types::INTERNAL_CHAT_CHANNEL_CREATED,
      Time.zone.now,
      channel: channel
    )
  end
end
