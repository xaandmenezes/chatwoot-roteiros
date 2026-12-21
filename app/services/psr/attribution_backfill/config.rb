require 'time'

class Psr::AttributionBackfill::Config
  DEFAULT_DAYS_BACK = 180
  DEFAULT_MAX_CONVERSATIONS = 500
  DEFAULT_BATCH_SIZE = 200
  MAX_BATCH_SIZE = 500
  DEFAULT_SLEEP_MS = 0
  MAX_SLEEP_MS = 5_000
  DEFAULT_MAX_REMOTE_FAILURES = 10
  TRUE_TOKENS = %w[true 1 yes].freeze
  FALSE_TOKENS = %w[false 0 no].freeze

  ALLOWED_OPTIONS = %i[
    dry_run inbox_id days_back since cursor_id until_at max_conversations
    batch_size enrich_remote sync_stage_transitions include_contact_labels
    sleep_ms max_remote_failures force_re_enrich snapshot_path
  ].freeze

  def self.build(options = {})
    new(options).build
  end

  def self.validate!(account:, config:)
    raise ArgumentError, 'account is required' unless account.is_a?(Account)

    validate_inbox!(account, config[:inbox_id])
    validate_window!(config)
  end

  def self.validate_inbox!(account, inbox_id)
    return if inbox_id.nil?
    return if account.inboxes.exists?(id: inbox_id)

    raise ArgumentError, "inbox_id=#{inbox_id} does not belong to account_id=#{account.id}"
  end

  def self.validate_window!(config)
    raise ArgumentError, 'cursor_id requires since' if config[:cursor_id].present? && config[:since].blank?
    return unless config[:since].present? && config[:until_at].present?

    raise ArgumentError, 'since must be <= until_at' if config[:since] > config[:until_at]
  end

  def self.parse_boolean!(value, name)
    return value if [true, false].include?(value)

    token = value.to_s.strip.downcase
    return true if TRUE_TOKENS.include?(token)
    return false if FALSE_TOKENS.include?(token)

    raise ArgumentError, "Invalid #{name}: #{value.inspect}; expected true or false"
  end

  def initialize(options)
    symbolized = options.to_h.symbolize_keys
    unknown_keys = symbolized.keys - ALLOWED_OPTIONS
    raise ArgumentError, "Unknown options: #{unknown_keys.join(', ')}" if unknown_keys.any?

    @options = symbolized
  end

  def build
    window_options.merge(runtime_options).merge(remote_options)
  end

  private

  def window_options
    since = parse_optional_time!(@options[:since], 'since')
    {
      inbox_id: parse_optional_positive_int!(@options[:inbox_id], 'inbox_id'),
      days_back: parse_days_back(since),
      since: since,
      cursor_id: parse_optional_positive_int!(@options[:cursor_id], 'cursor_id'),
      until_at: parse_optional_time!(@options[:until_at], 'until_at')
    }
  end

  def runtime_options
    {
      dry_run: self.class.parse_boolean!(@options.fetch(:dry_run, true), 'dry_run'),
      max_conversations: parse_positive_int!(@options.fetch(:max_conversations, DEFAULT_MAX_CONVERSATIONS), 'max_conversations'),
      batch_size: parse_batch_size!(@options.fetch(:batch_size, DEFAULT_BATCH_SIZE)),
      sync_stage_transitions: self.class.parse_boolean!(@options.fetch(:sync_stage_transitions, true), 'sync_stage_transitions'),
      include_contact_labels: self.class.parse_boolean!(@options.fetch(:include_contact_labels, false), 'include_contact_labels')
    }
  end

  def remote_options
    {
      enrich_remote: self.class.parse_boolean!(@options.fetch(:enrich_remote, true), 'enrich_remote'),
      force_re_enrich: self.class.parse_boolean!(@options.fetch(:force_re_enrich, false), 'force_re_enrich'),
      snapshot_path: @options[:snapshot_path].to_s.strip.presence,
      sleep_ms: parse_non_negative_int!(@options.fetch(:sleep_ms, DEFAULT_SLEEP_MS), 'sleep_ms', max: MAX_SLEEP_MS),
      max_remote_failures: parse_positive_int!(@options.fetch(:max_remote_failures, DEFAULT_MAX_REMOTE_FAILURES), 'max_remote_failures')
    }
  end

  def parse_days_back(since)
    raw = @options[:days_back]
    return nil if since.present? && raw.blank?

    parse_positive_int!(raw.presence || DEFAULT_DAYS_BACK, 'days_back')
  end

  def parse_batch_size!(value)
    parsed = parse_positive_int!(value, 'batch_size')
    return parsed if parsed <= MAX_BATCH_SIZE

    raise ArgumentError, "Invalid batch_size: #{value.inspect}; maximum is #{MAX_BATCH_SIZE}"
  end

  def parse_optional_time!(value, name)
    return nil if value.blank?
    return value.utc if value.is_a?(Time)

    Time.iso8601(value.to_s.strip).utc
  rescue ArgumentError
    raise ArgumentError, "Invalid #{name}: expected ISO 8601 timestamp"
  end

  def parse_optional_positive_int!(value, name)
    return nil if value.blank?

    parse_positive_int!(value, name)
  end

  def parse_positive_int!(value, name)
    parsed = Integer(value.to_s.strip, 10)
    raise ArgumentError, "Invalid #{name}: must be > 0" unless parsed.positive?

    parsed
  rescue ArgumentError
    raise ArgumentError, "Invalid #{name}: #{value.inspect}; expected positive integer"
  end

  def parse_non_negative_int!(value, name, max:)
    parsed = Integer(value.to_s.strip, 10)
    raise ArgumentError, "Invalid #{name}: must be between 0 and #{max}" unless parsed.between?(0, max)

    parsed
  rescue ArgumentError
    raise ArgumentError, "Invalid #{name}: #{value.inspect}; expected integer between 0 and #{max}"
  end
end
