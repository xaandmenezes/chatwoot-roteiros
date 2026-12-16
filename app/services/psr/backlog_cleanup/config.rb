require 'securerandom'
require 'time'

class Psr::BacklogCleanup::Config
  DEFAULT_OLDER_THAN_DAYS = 7
  DEFAULT_AGENT_LAST_OLDER_THAN_DAYS = 3
  DEFAULT_PROTECTED_LABELS = %w[dez2026 dezembro2026 pagamento-pendente].freeze
  DEFAULT_CHUNK_SIZE = 500
  MAX_CHUNK_SIZE = 1_000
  DEFAULT_TIMEZONE = 'America/Sao_Paulo'.freeze
  BATCH_ID_PATTERN = /\A[a-zA-Z0-9._-]{1,80}\z/
  DISABLED_TOKENS = %w[off none false].freeze
  TRUE_TOKENS = %w[true 1 yes].freeze
  FALSE_TOKENS = %w[false 0 no].freeze

  ALLOWED_OPTIONS = %i[
    dry_run batch_id older_than_days agent_last_older_than_days
    protected_labels unassign limit reference_at chunk_size
  ].freeze

  def self.build(options = {})
    new(options).build
  end

  def self.validate!(account:, inbox:, config:)
    validate_scope!(account, inbox)
    validate_windows!(config)
  end

  def self.validate_scope!(account, inbox)
    raise ArgumentError, 'account is required' unless account.is_a?(Account)
    raise ArgumentError, 'inbox is required' unless inbox.is_a?(Inbox)
    raise ArgumentError, 'inbox does not belong to account' unless inbox.account_id == account.id
  end

  def self.validate_windows!(config)
    agent_days = config[:agent_last_older_than_days]
    return if agent_days.nil? || agent_days <= config[:older_than_days]

    raise ArgumentError, 'agent_last_older_than_days must be <= older_than_days'
  end

  def self.reference_date(account:, reference_at:)
    timezone = account.settings.is_a?(Hash) ? account.settings['reporting_timezone'].to_s.strip.presence : nil
    zone = ActiveSupport::TimeZone[timezone || DEFAULT_TIMEZONE] || ActiveSupport::TimeZone[DEFAULT_TIMEZONE]
    reference_at.in_time_zone(zone).to_date
  end

  def self.validate_batch_id!(batch_id)
    value = batch_id.to_s.strip
    return value if value.match?(BATCH_ID_PATTERN)

    raise ArgumentError, "Invalid batch_id #{batch_id.inspect}; allowed pattern: #{BATCH_ID_PATTERN.source}"
  end

  def self.parse_boolean!(value, name)
    return value if [true, false].include?(value)

    token = value.to_s.strip.downcase
    return true if TRUE_TOKENS.include?(token)
    return false if FALSE_TOKENS.include?(token)

    raise ArgumentError, "Invalid #{name}: #{value.inspect}; expected true or false"
  end

  def initialize(options)
    unknown_keys = options.keys - ALLOWED_OPTIONS
    raise ArgumentError, "Unknown options: #{unknown_keys.join(', ')}" if unknown_keys.any?

    @options = options
  end

  def build
    reference_at = parse_reference_at(@options[:reference_at])
    window_options(reference_at).merge(runtime_options(reference_at))
  end

  private

  def window_options(reference_at)
    {
      reference_at: reference_at,
      older_than_days: parse_positive_int!(@options.fetch(:older_than_days, DEFAULT_OLDER_THAN_DAYS), 'older_than_days'),
      agent_last_older_than_days: parse_agent_last_days(@options.fetch(:agent_last_older_than_days, DEFAULT_AGENT_LAST_OLDER_THAN_DAYS)),
      protected_labels: parse_protected_labels(@options.key?(:protected_labels) ? @options[:protected_labels] : DEFAULT_PROTECTED_LABELS)
    }
  end

  def runtime_options(reference_at)
    {
      dry_run: self.class.parse_boolean!(@options.fetch(:dry_run, true), 'dry_run'),
      batch_id: resolve_batch_id(reference_at),
      unassign: self.class.parse_boolean!(@options.fetch(:unassign, true), 'unassign'),
      limit: parse_optional_positive_int!(@options[:limit], 'limit'),
      chunk_size: parse_chunk_size!(@options.fetch(:chunk_size, DEFAULT_CHUNK_SIZE))
    }
  end

  def resolve_batch_id(reference_at)
    raw = @options[:batch_id].to_s.strip.presence
    return self.class.validate_batch_id!(raw) if raw

    "psr-backlog-#{reference_at.utc.strftime('%Y%m%dT%H%M%SZ')}-#{SecureRandom.hex(4)}"
  end

  def parse_reference_at(value)
    return Time.current.utc if value.blank?
    return value.utc if value.is_a?(Time)

    Time.iso8601(value.to_s.strip).utc
  rescue ArgumentError
    raise ArgumentError, 'Invalid reference_at: expected ISO 8601 timestamp'
  end

  def parse_agent_last_days(value)
    return if value.nil? || disabled_token?(value)

    parse_positive_int!(value, 'agent_last_older_than_days')
  end

  def parse_protected_labels(value)
    return [] if value.nil? || disabled_token?(value)

    items = value.is_a?(String) ? value.split(',') : Array(value)
    items.map { |label| label.to_s.strip.downcase }.reject(&:empty?).uniq
  end

  def disabled_token?(value)
    return true if value == false
    return false unless value.is_a?(String) || value.is_a?(Symbol)

    DISABLED_TOKENS.include?(value.to_s.strip.downcase)
  end

  def parse_optional_positive_int!(value, name)
    return if value.blank?

    parse_positive_int!(value, name)
  end

  def parse_positive_int!(value, name)
    parsed = parse_integer!(value, name)
    raise ArgumentError, "#{name} must be positive" unless parsed.positive?

    parsed
  end

  def parse_integer!(value, name)
    Integer(value.to_s.strip, 10)
  rescue ArgumentError, TypeError
    raise ArgumentError, "Invalid #{name}: #{value.inspect}"
  end

  def parse_chunk_size!(value)
    parsed = parse_positive_int!(value, 'chunk_size')
    return parsed if parsed <= MAX_CHUNK_SIZE

    raise ArgumentError, "chunk_size must be between 1 and #{MAX_CHUNK_SIZE}"
  end
end
