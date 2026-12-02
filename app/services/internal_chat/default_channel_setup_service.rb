class InternalChat::DefaultChannelSetupService
  DEFAULT_CHANNEL_NAME = 'geral'.freeze

  pattr_initialize [:account!]

  def perform
    channel = find_or_create_default_channel
    account.users.find_each do |user|
      channel.members.find_or_create_by!(user_id: user.id)
    end
    channel
  end

  def add_user(user)
    channel = find_or_create_default_channel
    channel.members.find_or_create_by!(user_id: user.id)
    channel
  end

  private

  def find_or_create_default_channel
    account.internal_chat_channels.find_or_create_by!(
      name: DEFAULT_CHANNEL_NAME,
      channel_type: :public_channel
    ) do |channel|
      channel.description = I18n.t('internal_chat.default_channel_description')
      channel.last_activity_at = Time.current
    end
  end
end
