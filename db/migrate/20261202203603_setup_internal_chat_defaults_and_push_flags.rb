class SetupInternalChatDefaultsAndPushFlags < ActiveRecord::Migration[7.1]
  def up
    Account.find_each do |account|
      InternalChat::DefaultChannelSetupService.new(account: account).perform
    rescue StandardError => e
      Rails.logger.error "Failed to setup internal chat defaults for account #{account.id}: #{e.message}"
    end

    NotificationSetting.where.not(push_flags: 0).find_each do |setting|
      next if setting.push_internal_chat_mention? || setting.push_internal_chat_new_message?

      setting.push_internal_chat_mention = true
      setting.push_internal_chat_new_message = true
      setting.save!(validate: false)
    end
  end

  def down
    # Data backfill is intentionally a no-op on rollback to preserve user data and preferences.
  end
end
