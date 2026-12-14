require 'securerandom'
require 'time'

class UmblerImport::BulkConfig
  ALLOWED_OPTIONS = %i[
    token organization_id channel_ids channel_names since_at until_at filter_mode
    dry_run limit max_media_bytes skip_media conversation_status batch_id state_file
    ryze_overlap_channel_ids ryze_cutoff_at min_free_disk_gb request_interval_ms
    page_size max_consecutive_errors progress_every output disk_guard sleeper
  ].freeze

  DEFAULT_REQUEST_INTERVAL_MS = 120
  DEFAULT_PAGE_SIZE = UmblerImport::Client::BULK_CHATS_PAGE_SIZE
  DEFAULT_MAX_CONSECUTIVE_ERRORS = 10
  DEFAULT_PROGRESS_EVERY = 25

  def self.build(options)
    new(options).build
  end

  def self.validate!(account:, inbox:, config:)
    validate_scope!(account, inbox)
    validate_limits!(config)
  end

  def self.validate_scope!(account, inbox)
    raise ArgumentError, 'account is required' unless account.is_a?(Account)
    raise ArgumentError, 'inbox is required' unless inbox.is_a?(Inbox)
    raise ArgumentError, 'inbox does not belong to account' unless inbox.account_id == account.id
    raise ArgumentError, 'Umbler bulk importer only supports Channel::Api inboxes' unless inbox.api?
  end

  def self.validate_limits!(config)
    raise ArgumentError, 'max_media_bytes must be positive' unless config[:max_media_bytes].is_a?(Integer) && config[:max_media_bytes].positive?
    raise ArgumentError, 'until_at must be after since_at' if config[:until_at] <= config[:since_at]
    return unless config[:ryze_cutoff_at].present? && config[:ryze_overlap_channel_ids].empty?

    raise ArgumentError, 'RYZE_OVERLAP_CHANNEL_IDS is required when RYZE_CUTOFF_AT is set'
  end

  def self.state_metadata(account:, inbox:, config:)
    {
      'account_id' => account.id, 'inbox_id' => inbox.id, 'filter_mode' => config[:filter_mode],
      'since' => config[:since_at].utc.iso8601, 'until' => config[:until_at].utc.iso8601,
      'explicit_until' => config[:explicit_until],
      'ryze_overlap_channel_ids' => config[:ryze_overlap_channel_ids],
      'ryze_cutoff_at' => config[:ryze_cutoff_at]&.utc&.iso8601
    }
  end

  def self.explicit_resume_checks(config)
    {
      batch_id: config[:explicit_batch_id], filter_mode: config[:explicit_filter_mode],
      since: config[:explicit_since], until: config[:explicit_until]
    }
  end

  def self.sync_from_state!(config, state)
    config[:batch_id] = state['batch_id'] if state['batch_id'].present?
    sync_window_from_state!(config, state)
    sync_ryze_from_state!(config, state)
  end

  def self.sync_window_from_state!(config, state)
    config[:filter_mode] = state['filter_mode'] if state['filter_mode'].present?
    config[:since_at] = Time.iso8601(state['since']).utc if state['since'].present?
    config[:until_at] = Time.iso8601(state['until']).utc if state['until'].present?
    config[:explicit_until] = state['explicit_until'] == true if state.key?('explicit_until')
  end

  def self.sync_ryze_from_state!(config, state)
    if config[:ryze_overlap_channel_ids].empty? && Array(state['ryze_overlap_channel_ids']).any?
      config[:ryze_overlap_channel_ids] = Array(state['ryze_overlap_channel_ids'])
    end
    config[:ryze_cutoff_at] ||= Time.iso8601(state['ryze_cutoff_at']).utc if state['ryze_cutoff_at'].present?
  end

  def initialize(options)
    unknown_keys = options.keys - ALLOWED_OPTIONS
    raise ArgumentError, "Unknown options: #{unknown_keys.join(', ')}" if unknown_keys.any?

    @options = options
  end

  def build
    batch_id = @options[:batch_id].to_s.strip.presence || generate_batch_id
    UmblerImport::StateStore.validate_batch_id!(batch_id)

    window_config.merge(channel_config).merge(runtime_config(batch_id))
  end

  private

  def window_config
    {
      since_at: parse_time_option(@options[:since_at], 'since_at') || 6.months.ago.utc,
      until_at: parse_time_option(@options[:until_at], 'until_at') || Time.current.utc,
      explicit_since: @options[:since_at].present?,
      explicit_until: @options[:until_at].present?,
      explicit_filter_mode: @options[:filter_mode].present?,
      explicit_batch_id: @options[:batch_id].present?,
      filter_mode: normalize_filter_mode!(@options[:filter_mode])
    }
  end

  def channel_config
    {
      token: @options[:token].to_s.strip.presence,
      organization_id: @options[:organization_id].to_s.strip.presence,
      channel_ids: UmblerImport::ChannelMatcher.normalize_list(@options[:channel_ids]),
      channel_names: UmblerImport::ChannelMatcher.normalize_list(@options[:channel_names]),
      ryze_overlap_channel_ids: UmblerImport::ChannelMatcher.normalize_list(@options[:ryze_overlap_channel_ids]),
      ryze_cutoff_at: parse_time_option(@options[:ryze_cutoff_at], 'ryze_cutoff_at')
    }
  end

  def runtime_config(batch_id)
    {
      dry_run: @options.fetch(:dry_run, true),
      limit: normalize_optional_positive_int!(@options[:limit], 'limit'),
      max_media_bytes: @options.fetch(:max_media_bytes, UmblerImport::MediaDownloader::DEFAULT_MAX_MEDIA_BYTES),
      skip_media: @options.fetch(:skip_media, false) == true,
      conversation_status: UmblerImport::RecordWriter.normalize_conversation_status!(@options[:conversation_status]),
      batch_id: batch_id,
      state_file: @options[:state_file].to_s.strip.presence,
      min_free_disk_gb: @options.fetch(:min_free_disk_gb, UmblerImport::DiskGuard::DEFAULT_MIN_FREE_GB),
      request_interval_ms: normalize_non_negative_int!(@options.fetch(:request_interval_ms, DEFAULT_REQUEST_INTERVAL_MS), 'request_interval_ms'),
      page_size: normalize_page_size!(@options.fetch(:page_size, DEFAULT_PAGE_SIZE)),
      max_consecutive_errors: normalize_positive_int!(@options.fetch(:max_consecutive_errors, DEFAULT_MAX_CONSECUTIVE_ERRORS),
                                                      'max_consecutive_errors'),
      progress_every: normalize_positive_int!(@options.fetch(:progress_every, DEFAULT_PROGRESS_EVERY), 'progress_every')
    }
  end

  def normalize_filter_mode!(value)
    mode = value.to_s.strip.downcase.presence || 'activity'
    return mode if UmblerImport::Client::ALLOWED_FILTER_MODES.include?(mode)

    raise ArgumentError, "Invalid filter_mode #{value.inspect}; allowed values: #{UmblerImport::Client::ALLOWED_FILTER_MODES.join(', ')}"
  end

  def parse_time_option(value, name)
    return if value.blank?
    return value.utc if value.is_a?(Time)

    Time.iso8601(value.to_s.strip).utc
  rescue ArgumentError
    raise ArgumentError, "Invalid #{name}: expected ISO 8601 timestamp"
  end

  def normalize_optional_positive_int!(value, name)
    return if value.blank?

    normalize_positive_int!(value, name)
  end

  def normalize_positive_int!(value, name)
    parsed = Integer(value.to_s, 10)
    raise ArgumentError, "#{name} must be positive" unless parsed.positive?

    parsed
  rescue ArgumentError, TypeError
    raise ArgumentError, "Invalid #{name}: #{value.inspect}"
  end

  def normalize_non_negative_int!(value, name)
    parsed = Integer(value.to_s, 10)
    raise ArgumentError, "#{name} must be non-negative" if parsed.negative?

    parsed
  rescue ArgumentError, TypeError
    raise ArgumentError, "Invalid #{name}: #{value.inspect}"
  end

  def normalize_page_size!(value)
    parsed = normalize_positive_int!(value, 'page_size')
    return parsed if parsed <= UmblerImport::Client::MAX_CHATS_PAGE_SIZE

    raise ArgumentError, "page_size must be <= #{UmblerImport::Client::MAX_CHATS_PAGE_SIZE}"
  end

  def generate_batch_id
    "umbler-bulk-#{Time.current.utc.strftime('%Y%m%dT%H%M%SZ')}-#{SecureRandom.hex(4)}"
  end
end
