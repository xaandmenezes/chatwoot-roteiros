class UmblerImport::ChannelMatcher
  LIVE_STATE = 'Live'.freeze
  EXCLUDED_BULK_CHANNEL_TYPES = %w[welcomer members].freeze
  EXCLUDED_BULK_DISCRIMINATORS = %w[
    OrganizationWelcomerChannelReferenceModel
    OrganizationMembersChannelReferenceModel
    OrganizationInternalChannelReferenceBaseModel
  ].freeze

  def self.resolve!(channels, channel_name:, channel_id:)
    matches = filter_channels(channels, channel_name: channel_name, channel_id: channel_id)
    return matches.first if matches.one?

    raise UmblerImport::ChatSelector::ChatNotFoundError, 'No matching Umbler channel found' if matches.empty?

    raise UmblerImport::ChatSelector::SelectionError,
          "Multiple Umbler channels matched (#{matches.size}); specify CHANNEL_ID or exact CHANNEL_NAME"
  end

  def self.resolve_bulk!(channels, channel_ids: [], channel_names: [])
    ids = normalize_list(channel_ids)
    names = normalize_list(channel_names)
    return default_live_channels!(channels) if ids.empty? && names.empty?

    selected = ids.map { |id| resolve!(channels, channel_name: nil, channel_id: id) }
    selected.concat(names.map { |name| resolve!(channels, channel_name: name, channel_id: nil) })
    selected.uniq { |ch| ch['id'] }
  end

  def self.validate_overlap_ids!(channels, overlap_ids)
    return if overlap_ids.empty?

    known_ids = channels.map { |ch| ch['id'].to_s }
    unknown = overlap_ids - known_ids
    return if unknown.empty?

    raise ArgumentError, "Unknown RYZE_OVERLAP_CHANNEL_IDS: #{unknown.join(', ')} (specify Umbler channel IDs, not names)"
  end

  def self.validate_chat!(chat, channel_name:, channel_id:)
    chat_channel = chat['channel'].is_a?(Hash) ? chat['channel'] : {}
    check_channel_id!(chat, chat_channel, channel_id) if channel_id.present?
    check_channel_name!(chat, chat_channel, channel_name, allow_deleted: channel_id.present?) if channel_name.present?
  end

  def self.normalize_list(values)
    raw = values.is_a?(String) ? values.split(',') : Array(values)
    raw.filter_map { |value| value.to_s.strip.presence }.uniq
  end

  class << self
    private

    def default_live_channels!(channels)
      eligible = channels.select { |ch| eligible_live_channel?(ch) }
      raise UmblerImport::ChatSelector::ChatNotFoundError, 'No eligible Live Umbler channels found' if eligible.empty?

      eligible
    end

    def eligible_live_channel?(channel)
      return false unless channel.is_a?(Hash) && channel['state'].to_s.strip == LIVE_STATE

      type = channel['channelType'].to_s.strip.downcase
      return false if EXCLUDED_BULK_CHANNEL_TYPES.include?(type)

      EXCLUDED_BULK_DISCRIMINATORS.exclude?(channel['_t'].to_s.strip)
    end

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
