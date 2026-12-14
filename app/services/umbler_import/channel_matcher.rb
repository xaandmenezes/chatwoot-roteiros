class UmblerImport::ChannelMatcher
  LIVE_STATE = 'Live'.freeze

  def self.resolve!(channels, channel_name:, channel_id:)
    matches = filter_channels(channels, channel_name: channel_name, channel_id: channel_id)
    return matches.first if matches.one?

    raise UmblerImport::ChatSelector::ChatNotFoundError, 'No matching Umbler channel found' if matches.empty?

    raise UmblerImport::ChatSelector::SelectionError,
          "Multiple Umbler channels matched (#{matches.size}); specify CHANNEL_ID or exact CHANNEL_NAME"
  end

  def self.validate_chat!(chat, channel_name:, channel_id:)
    chat_channel = chat['channel'].is_a?(Hash) ? chat['channel'] : {}
    check_channel_id!(chat, chat_channel, channel_id) if channel_id.present?
    check_channel_name!(chat, chat_channel, channel_name, allow_deleted: channel_id.present?) if channel_name.present?
  end

  class << self
    private

    def filter_channels(channels, channel_name:, channel_id:)
      return channels.select { |ch| ch['id'].to_s == channel_id.to_s.strip } if channel_id.present?
      return channels if channel_name.blank? && channels.one?
      raise ArgumentError, 'Specify CHANNEL_NAME or CHANNEL_ID when multiple Umbler channels exist' if channel_name.blank?

      match_by_name(channels, channel_name)
    end

    def match_by_name(channels, channel_name)
      target = channel_name.to_s.strip
      live = channels.select { |ch| ch['state'].to_s.strip == LIVE_STATE }
      [live, channels].each do |pool|
        exact = pool.select { |ch| ch['name'].to_s.strip == target }
        return exact if exact.any?

        insensitive = pool.select { |ch| ch['name'].to_s.strip.downcase == target.downcase }
        return insensitive if insensitive.any?
      end
      []
    end

    def check_channel_id!(chat, chat_channel, channel_id)
      return if chat_channel['id'].to_s == channel_id.to_s.strip

      raise UmblerImport::ChatSelector::InvalidChatError, "Umbler chat '#{chat['id']}' does not belong to channel_id '#{channel_id}'"
    end

    def check_channel_name!(chat, chat_channel, channel_name, allow_deleted: false)
      if !allow_deleted && chat_channel['state'].to_s.strip.casecmp('Deleted').zero?
        raise UmblerImport::ChatSelector::InvalidChatError,
              "Umbler chat '#{chat['id']}' belongs to a Deleted channel; specify CHANNEL_ID explicitly to import it"
      end

      return if chat_channel['name'].to_s.strip.downcase == channel_name.to_s.strip.downcase

      raise UmblerImport::ChatSelector::InvalidChatError, "Umbler chat '#{chat['id']}' does not belong to channel '#{channel_name}'"
    end
  end
end
