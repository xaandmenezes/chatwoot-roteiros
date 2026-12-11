class Ryze::AudioDelivery
  UNKNOWN_ERROR = 'ryze_delivery_unknown'.freeze
  STATUS_KEY = 'ryze_audio_bridge_status'.freeze
  MEDIA_FILE_TYPES = %w[image audio video file].freeze
  # A bad gateway or unavailable proxy refused the request before the bridge saw it, so resend stays safe.
  # A 504 is deliberately absent: the upstream did receive the request and may still deliver it.
  UNREACHABLE_CODES = %w[502 503].freeze
  UNCERTAIN_CAUSES = [Net::ReadTimeout, EOFError, Errno::EPIPE, Errno::ECONNRESET, Errno::ECONNABORTED].freeze

  def self.applies?(message)
    return false if Ryze::OutboundDelivery.direct?(message)
    return false unless message.inbox_id.to_s == ENV['RYZE_INBOX_ID'] && message.outgoing? && !message.private?
    return false unless message.inbox.api?

    # The callback identifies a message, so its receipt can only identify one attachment.
    attachments = message.attachments.to_a
    attachments.one? && MEDIA_FILE_TYPES.include?(attachments.first.file_type)
  end

  def self.confirmed?(message)
    %w[sent delivered read].include?(message.additional_attributes&.fetch(STATUS_KEY, nil))
  end

  def self.uncertain_transport?(error)
    if error.is_a?(SafeFetch::HttpError)
      code = error.message.to_s[/\A(5\d{2})\b/, 1]
      return code.present? && UNREACHABLE_CODES.exclude?(code)
    end
    return false unless error.is_a?(SafeFetch::FetchError)

    UNCERTAIN_CAUSES.any? { |type| error.cause.is_a?(type) }
  end

  # Called under the message row lock. A locally initialized "sent" is not a receipt.
  def self.apply_source(message, status, source)
    return true unless applies?(message)

    attributes = message.additional_attributes.to_h

    case source
    when :api_inbox_webhook
      return transport_failure_applicable?(message, attributes)
    when :ryze_bridge
      return record_callback(message, status, attributes)
    when :agent_retry
      message.additional_attributes = message.additional_attributes&.except(STATUS_KEY)
    else
      # Unattributed updates (e.g. non-bridge actors) still obey receipt guards without recording a bridge receipt.
      # Callbacks still lack an attempt_id, so concurrent callbacks across attempts remain a documented limitation.
      return !stale_callback?(message, attributes[STATUS_KEY], status)
    end
    true
  end

  # A transport error is authoritative only until the bridge reports the outcome.
  # A recorded failure already describes this delivery, so only the uncertain placeholder can be refined.
  def self.transport_failure_applicable?(message, attributes)
    return false if attributes.key?(STATUS_KEY) || delivery_confirmed?(message)
    return message.external_error.blank? || message.external_error == UNKNOWN_ERROR if message.failed?

    true
  end

  def self.record_callback(message, status, attributes)
    return false if stale_callback?(message, attributes[STATUS_KEY], status)

    message.external_error = 'ryze_delivery_failed' if status == 'failed' && message.external_error == UNKNOWN_ERROR
    message.additional_attributes = attributes.merge(STATUS_KEY => status)
    true
  end

  def self.stale_callback?(message, receipt, status)
    # A rejected delivery already identifies this occurrence; a repeated rejection adds no new outcome.
    return delivery_confirmed?(message) || receipt == 'failed' if status == 'failed'

    status == 'sent' && receipt == 'failed'
  end

  def self.delivery_confirmed?(message)
    message.delivered? || message.read?
  end
  private_class_method :transport_failure_applicable?, :record_callback, :stale_callback?, :delivery_confirmed?
end
