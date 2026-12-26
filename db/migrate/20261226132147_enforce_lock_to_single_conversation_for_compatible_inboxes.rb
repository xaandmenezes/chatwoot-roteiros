class EnforceLockToSingleConversationForCompatibleInboxes < ActiveRecord::Migration[8.1]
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

  def up
    channel_types_sql = COMPATIBLE_CHANNEL_TYPES.map { |channel_type| connection.quote(channel_type) }.join(', ')

    execute <<~SQL.squish
      UPDATE inboxes
      SET lock_to_single_conversation = TRUE, updated_at = NOW()
      WHERE lock_to_single_conversation = FALSE
        AND channel_type IN (#{channel_types_sql})
    SQL
  end

  def down
    # No-op: previous per-inbox lock_to_single_conversation states cannot be inferred on rollback.
  end
end
