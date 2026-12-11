class Psr::TravelDates::DateNormalizer
  START_KEY = 'data_de_chegada'.freeze
  END_KEY = 'fim_da_viagem'.freeze
  NOON_UTC_SUFFIX = 'T12:00:00.000Z'.freeze

  ISO_DATE_PATTERN = /\A(\d{4})-(\d{2})-(\d{2})\z/
  ISO_DATETIME_PATTERN = /\A(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?(?:Z|[+-]\d{2}:?\d{2})?\z/

  def self.parse(value)
    return value.to_date if value.is_a?(DateTime) || value.is_a?(Time) || value.is_a?(ActiveSupport::TimeWithZone)
    return value if value.is_a?(Date)
    return unless value.is_a?(String)

    parse_string(value.strip)
  end

  def self.format_chatwoot(value)
    date = parse(value)
    return unless date

    "#{date.iso8601}#{NOON_UTC_SUFFIX}"
  end

  def self.format_viari(value)
    parse(value)&.iso8601
  end

  def self.coherent_pair?(start_value, end_value)
    start_date = parse(start_value)
    end_date = parse(end_value)
    return true if start_date.nil? || end_date.nil?

    end_date >= start_date
  end

  def self.normalize_pair(data_de_chegada: nil, fim_da_viagem: nil)
    start_date = parse(data_de_chegada)
    end_date = parse(fim_da_viagem)

    if start_date && end_date && end_date < start_date
      return { data_de_chegada: nil, fim_da_viagem: nil, coherent: false }
    end

    { data_de_chegada: start_date, fim_da_viagem: end_date, coherent: true }
  end

  def self.contact_dates(contact)
    attrs = contact&.custom_attributes
    attrs = {} unless attrs.is_a?(Hash)

    {
      START_KEY => format_viari(attrs[START_KEY]),
      END_KEY => format_viari(attrs[END_KEY])
    }
  end

  def self.dates_present?(contact)
    dates = contact_dates(contact)
    dates[START_KEY].present? && dates[END_KEY].present?
  end

  def self.parse_string(str)
    return if str.blank?

    if (match = ISO_DATE_PATTERN.match(str))
      return build_date(match[1], match[2], match[3])
    end

    match = ISO_DATETIME_PATTERN.match(str)
    return unless match && valid_time_parts?(match[4], match[5], match[6])

    build_date(match[1], match[2], match[3])
  end

  def self.valid_time_parts?(hour, minute, second)
    hour.to_i <= 23 && minute.to_i <= 59 && second.to_i <= 59
  end

  def self.build_date(year, month, day)
    Date.new(year.to_i, month.to_i, day.to_i)
  rescue Date::Error
    nil
  end

  private_class_method :parse_string, :valid_time_parts?, :build_date
end
