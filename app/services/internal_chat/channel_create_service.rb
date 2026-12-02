class InternalChat::ChannelCreateService
  pattr_initialize [:account!, :user!, :params!]

  def perform
    channel = build_channel
    ActiveRecord::Base.transaction do
      channel.save!
      add_creator_and_members(channel)
    end
    dispatch_channel_created(channel)
    channel
  end

  private

  def build_channel
    channel = account.internal_chat_channels.new(channel_attributes)
    channel.created_by = user
    channel.category = resolved_category if params[:category_id].present?
    validate_non_direct_message!(channel)
    channel
  end

  def channel_attributes
    {
      name: params[:name],
      description: params[:description],
      channel_type: params[:channel_type].presence || :public_channel
    }
  end

  def resolved_category
    account.internal_chat_categories.find(params[:category_id])
  end

  def validate_non_direct_message!(channel)
    return unless channel.direct_message?

    channel.errors.add(:channel_type, I18n.t('errors.internal_chat.use_dm_endpoint'))
    raise ActiveRecord::RecordInvalid, channel
  end

  def add_creator_and_members(channel)
    channel.members.create!(user: user, role: :admin, last_read_at: Time.current)
    additional_member_ids.each do |member_id|
      channel.members.find_or_create_by!(user_id: member_id)
    end
  end

  def additional_member_ids
    requested_ids = Array(params[:member_ids]).map(&:to_i).uniq - [user.id]
    return [] if requested_ids.empty?

    account.account_users.where(user_id: requested_ids).pluck(:user_id)
  end

  def dispatch_channel_created(channel)
    Rails.configuration.dispatcher.dispatch(
      Events::Types::INTERNAL_CHAT_CHANNEL_CREATED,
      Time.zone.now,
      channel: channel
    )
  end
end
