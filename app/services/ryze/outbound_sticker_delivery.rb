class Ryze::OutboundStickerDelivery
  DEFAULT_PACK_NAME = 'Porto Seguro Roteiros'.freeze
  DEFAULT_PACK_PUBLISHER = 'Porto Seguro Roteiros'.freeze
  READ_TIMEOUT = 15
  REQUEST_BUDGET = 20
  ERROR_CODE_MAP = {
    'sticker_too_large' => 'ryze_sticker_too_large',
    'image_invalid_sticker' => 'ryze_image_invalid_sticker',
    'disconnected' => 'ryze_disconnected',
    'image_download_failed' => 'ryze_image_download_failed'
  }.freeze

  def self.accepted_response_data(response, body, conversation:, sticker:)
    data = body['data']
    return unless accepted_status?(response, body) && valid_response_data?(data, sticker: sticker)

    chat_jid = Ryze::OutgoingEditEligibility.conversation_jid(conversation)
    return unless chat_jid && [data['chat']['jid'], data['chat']['lid']].include?(chat_jid)

    data if Ryze::OutboundDelivery.provider_id?(data['messageId'])
  end

  def self.accepted_status?(response, body)
    response.code == '200' && body['success'] == true && body['status'] == 'sent'
  end

  def self.rejection_outcome(response, body)
    return ['unknown', nil] unless definite_rejection?(response, body)

    ['rejected', mapped_error_code(body)]
  end

  def self.valid_response_data?(data, sticker:)
    return false unless data.is_a?(Hash) && data['chat'].is_a?(Hash)

    if sticker
      %w[outgoing sent].include?(data['direction']) && data['messageType'] == 'sticker'
    else
      data['direction'] == 'outgoing' && data['messageType'] == 'text'
    end
  end

  def self.mapped_error_code(body)
    return unless body.is_a?(Hash) && body['success'] == false

    raw_error_codes(body).each do |candidate|
      mapped = ERROR_CODE_MAP[candidate]
      return mapped if mapped
    end
    nil
  end

  def self.definite_rejection?(response, body)
    return false unless body['success'] == false

    Ryze::OutboundDelivery::REJECTED_CODES.include?(response.code) ||
      (response.code == '503' && body['status'] == 'disconnected') ||
      mapped_error_code(body).present?
  end

  def self.raw_error_codes(body)
    error = body['error']
    codes = [body['code'], body['status']]
    if error.is_a?(String)
      codes << error
    elsif error.is_a?(Hash)
      codes.push(error['code'], error['type'], error['error'])
      codes << 'disconnected' if error['message'] == 'Instance is not connected to WhatsApp'
    end
    codes.filter_map { |value| value.strip.presence if value.is_a?(String) }
  end
  private_class_method :raw_error_codes

  def initialize(message, delivery:, tracking_source:)
    @message = message
    @delivery = delivery
    @tracking_source = tracking_source
  end

  def post(chat_jid)
    image_url = resolve_image_url
    return unless image_url

    client = Ryze::Client.new(
      instance: ENV.fetch('RYZE_INSTANCE_NAME'),
      token: ENV.fetch('RYZE_EDIT_API_TOKEN'),
      read_timeout: READ_TIMEOUT,
      request_budget: REQUEST_BUDGET
    )
    client.post('message/sticker', build_payload(chat_jid, image_url))
  end

  private

  def resolve_image_url
    blob = sticker_blob
    url_options = public_url_options
    return unless blob && url_options

    image_url = ActiveStorage::Current.set(url_options: url_options) { blob.url(expires_in: 10.minutes) }
    image_url if valid_https_url?(image_url)
  rescue ArgumentError, URI::InvalidURIError
    nil
  end

  def sticker_blob
    attachment = @message.attachments.first
    attachment.file.blob if attachment&.file&.attached?
  end

  def public_url_options
    source = ENV['RYZE_STICKER_PUBLIC_BASE_URL'].presence ||
             ENV['FRONTEND_URL'].presence ||
             Rails.application.routes.default_url_options
    normalize_url_options(source)
  end

  def normalize_url_options(source)
    return if source.blank?
    return parse_https_options(source) if source.is_a?(String)
    return unless source.is_a?(Hash)

    hash_https_options(source.symbolize_keys)
  end

  def hash_https_options(options)
    host = options[:host].to_s.strip
    protocol = options[:protocol].to_s.strip.downcase
    return if host.blank? || invalid_protocol?(protocol)
    return url_host_options(host, options[:port]) if url_like_host?(host)
    return unless protocol == 'https'

    parse_https_options("https://#{host}", port_override: options[:port], require_empty_path: true)
  end

  def invalid_protocol?(protocol)
    protocol.present? && protocol != 'https'
  end

  def url_like_host?(host)
    host.include?('://') || host.start_with?('/', 'data:')
  end

  def url_host_options(host, port)
    parsed = parse_https_options(host)
    parsed&.merge(port: port.presence || parsed[:port])&.compact
  end

  def parse_https_options(raw_url, port_override: nil, require_empty_path: false)
    value = raw_url.to_s.strip
    return if value.blank? || value.start_with?('/', 'data:')

    uri = URI.parse(value)
    return unless valid_https_uri?(uri, require_empty_path: require_empty_path)

    port = port_override.presence || (uri.port unless uri.port == 443)
    { host: uri.host, protocol: 'https', port: port }.compact
  rescue URI::InvalidURIError
    nil
  end

  def valid_https_uri?(uri, require_empty_path:)
    return false unless uri.is_a?(URI::HTTPS) && uri.host.present? && uri.userinfo.nil?
    return true unless require_empty_path

    uri.path.blank? && uri.query.blank? && uri.fragment.blank?
  end

  def valid_https_url?(url)
    return false unless url.is_a?(String) && url.present?

    uri = URI.parse(url.strip)
    uri.is_a?(URI::HTTPS) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end

  def build_payload(chat_jid, image_url)
    payload = {
      number: chat_jid,
      imageUrl: image_url,
      packName: @delivery['pack_name'].presence || ENV['RYZE_STICKER_PACK_NAME'].presence || DEFAULT_PACK_NAME,
      packPublisher: @delivery['pack_publisher'].presence || ENV['RYZE_STICKER_PACK_PUBLISHER'].presence || DEFAULT_PACK_PUBLISHER,
      source: @tracking_source
    }
    reply_id = reply_external_id
    payload[:replyTo] = reply_id if Ryze::OutboundDelivery.provider_id?(reply_id)
    payload
  end

  def reply_external_id
    attrs = @message.content_attributes
    return unless attrs.is_a?(Hash)

    (attrs['in_reply_to_external_id'] || attrs[:in_reply_to_external_id]).presence
  end
end
