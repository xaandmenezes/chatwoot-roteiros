require 'digest'

class Psr::TouchHistoryRecorder
  NOTE_FORMAT = 'Origem do contato: %<label>s · %<time>s [psr:%<marker>s]'.freeze

  def self.call(contact:, conversation:, channel:, identity:, **details)
    marker = Digest::SHA256.hexdigest("#{contact.id}:#{channel}:#{identity}").first(8)
    return if contact.notes.exists?(['content LIKE ?', "%[psr:#{marker}]%"])

    timezone = conversation.account.reporting_timezone.presence || 'UTC'
    time = details.fetch(:occurred_at).in_time_zone(timezone).strftime('%d/%m %H:%M')
    content = format(NOTE_FORMAT, label: details.fetch(:label), time: time, marker: marker)
    contact.notes.create!(content: content)
  rescue StandardError => e
    Rails.logger.warn("PSR touch history conversation=#{conversation.id} failed (#{e.class}: #{e.message})")
  end
end
