module InboxSingleConversationLock
  extend ActiveSupport::Concern

  COMPATIBLE_CHANNEL_TYPES = %w[
    Channel::Api
    Channel::FacebookPage
    Channel::Instagram
    Channel::Line
    Channel::Sms
    Channel::Telegram
    Channel::Tiktok
    Channel::TwilioSms
    Channel::Whatsapp
  ].freeze

  included do
    before_validation :enforce_single_conversation_lock
  end

  def supports_single_conversation_lock?
    COMPATIBLE_CHANNEL_TYPES.include?(channel_type.presence || channel&.class&.name)
  end

  private

  def enforce_single_conversation_lock
    self.lock_to_single_conversation = true if supports_single_conversation_lock?
  end
end
