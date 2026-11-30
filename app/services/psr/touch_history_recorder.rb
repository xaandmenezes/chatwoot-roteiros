require 'digest'

class Psr::TouchHistoryRecorder
  NOTE_FORMAT = 'Origem do contato: %<label>s · %<time>s [psr:%<marker>s]'.freeze
  TIME_FORMAT = '%d/%m %H:%M'.freeze
  TIME_WITH_YEAR_FORMAT = '%d/%m/%Y %H:%M'.freeze

  def self.call(contact:, conversation:, channel:, identity:, **details)
    marker = Digest::SHA256.hexdigest("#{contact.id}:#{channel}:#{identity}").first(8)
    contact.with_lock do
      return if contact.notes.exists?(['content LIKE ?', "%[psr:#{marker}]%"])

      timezone = conversation.account.reporting_timezone.presence || 'UTC'
      time = format_time(resolve_time(details[:occurred_at], conversation), timezone)
      content = format(NOTE_FORMAT, label: details.fetch(:label), time: time, marker: marker)
      contact.notes.create!(content: content)
    end
  rescue StandardError => e
    Rails.logger.warn("PSR touch history conversation=#{conversation.id} failed (#{e.class}: #{e.message})")
  end

  def self.resolve_time(occurred_at, conversation)
    parse_time(occurred_at) || conversation.created_at
  end
  private_class_method :resolve_time

  # The track_psr payload sends ISO-8601 strings; anything unparsable falls back to the
  # conversation creation time instead of failing the enrichment job.
  def self.parse_time(value)
    return value.in_time_zone if value.respond_to?(:in_time_zone)
    return if value.blank?

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end
  private_class_method :parse_time

  def self.format_time(time, timezone)
    local_time = time.in_time_zone(timezone)
    pattern = local_time.year == Time.current.in_time_zone(timezone).year ? TIME_FORMAT : TIME_WITH_YEAR_FORMAT
    local_time.strftime(pattern)
  end
  private_class_method :format_time
end
