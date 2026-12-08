class ScheduledMessages::TimezoneResolver
  DEFAULT_TIMEZONE = 'UTC'.freeze
  DATETIME_PATTERN = /\A(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?)?(?:\s?(Z|[+-]\d{2}:?\d{2}))?\z/i
  NUMERIC_PATTERN = /\A-?\d+(?:\.\d+)?\z/

  class << self
    def resolve(account: nil, inbox: nil, timezone: nil)
      candidates = [timezone, account&.reporting_timezone, inbox&.timezone, DEFAULT_TIMEZONE]
      candidates.each do |candidate|
        next if candidate.blank?

        zone = ActiveSupport::TimeZone[candidate.to_s]
        return zone if zone.present?
      end

      ActiveSupport::TimeZone[DEFAULT_TIMEZONE]
    end

    def timezone_name(account: nil, inbox: nil, timezone: nil)
      zone = resolve(account: account, inbox: inbox, timezone: timezone)
      canonical = zone.tzinfo&.name || zone.name
      canonical == 'Etc/UTC' ? DEFAULT_TIMEZONE : canonical
    end

    def parse(value, account: nil, inbox: nil, timezone: nil)
      return nil if value.blank?

      zone = resolve(account: account, inbox: inbox, timezone: timezone)
      return value.in_time_zone(zone) if time_like?(value)
      return zone.at(value) if value.is_a?(Integer) || value.is_a?(Float)
      return nil unless value.is_a?(String)

      parse_string(value.strip, zone)
    rescue ArgumentError, TZInfo::InvalidTimezoneIdentifier
      nil
    end

    def format_iso(time, account: nil, inbox: nil, timezone: nil)
      return nil if time.blank?

      zone = resolve(account: account, inbox: inbox, timezone: timezone)
      time.in_time_zone(zone).iso8601
    end

    def effective_timestamp(raw_value, fallback:)
      return fallback if raw_value.blank?
      return raw_value if time_like?(raw_value)
      return Time.zone.at(raw_value) if raw_value.is_a?(Numeric)
      return fallback unless raw_value.is_a?(String)

      parse_raw_string_timestamp(raw_value) || fallback
    end

    private

    def parse_raw_string_timestamp(raw)
      raw.match?(NUMERIC_PATTERN) ? Time.zone.at(raw.to_f) : Time.zone.parse(raw)
    rescue ArgumentError
      nil
    end

    def time_like?(value)
      value.is_a?(Time) || value.is_a?(DateTime) || value.is_a?(ActiveSupport::TimeWithZone)
    end

    def parse_string(str, zone)
      return nil if str.empty?
      return zone.at(str.include?('.') ? str.to_f : str.to_i) if str.match?(NUMERIC_PATTERN)

      match = str.match(DATETIME_PATTERN)
      return nil unless match && valid_calendar_parts?(match)

      zone.parse(str)
    end

    def valid_calendar_parts?(match)
      year, month, day = match[1..3].map(&:to_i)
      return false unless Date.valid_date?(year, month, day)
      return true if match[4].nil?

      hour = match[4].to_i
      minute = match[5].to_i
      second = match[6].to_i
      hour.between?(0, 23) && minute.between?(0, 59) && second.between?(0, 59)
    end
  end
end
