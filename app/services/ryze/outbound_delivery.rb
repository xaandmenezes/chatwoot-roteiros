class Ryze::OutboundDelivery
  DELIVERY_KEY = 'ryze_outbound_delivery'.freeze
  MIRROR_KEY = 'ryze_native_bridge_mirror'.freeze
  VERIFIED_ID_KEY = 'ryze_outbound_message_id'.freeze
  REPLACED_ID_KEY = 'ryze_replaced_message_id'.freeze
  PROVIDER_ID = /\A[a-zA-Z0-9_:-]{1,128}\z/
  PILOT_JID = /\A\d{8,20}@(s\.whatsapp\.net|lid)\z/
  REJECTED_CODES = %w[400 401 403 404 422 429].freeze
  SEND_DEADLINE = 2.minutes
  STICKER_DEFAULT_PACK_NAME = Ryze::OutboundStickerDelivery::DEFAULT_PACK_NAME
  STICKER_DEFAULT_PACK_PUBLISHER = Ryze::OutboundStickerDelivery::DEFAULT_PACK_PUBLISHER
  STICKER_READ_TIMEOUT = Ryze::OutboundStickerDelivery::READ_TIMEOUT
  STICKER_REQUEST_BUDGET = Ryze::OutboundStickerDelivery::REQUEST_BUDGET
  RYZE_ERROR_CODE_MAP = Ryze::OutboundStickerDelivery::ERROR_CODE_MAP
  SCOPE_KEYS = %w[RYZE_INSTANCE_NAME RYZE_EDIT_API_TOKEN RYZE_INBOX_ID RYZE_PILOT_CHAT_JID RYZE_EDIT_CONVERSATION_ID
                  RYZE_NATIVE_BRIDGE_USER_ID].freeze
  DIRECT_SCOPE_KEYS = %w[RYZE_INSTANCE_NAME RYZE_EDIT_API_TOKEN RYZE_INBOX_ID RYZE_NATIVE_BRIDGE_USER_ID].freeze

  class << self
    def configured_pilot?(conversation)
      bridge_user_id.present? && Ryze::OutgoingEditEligibility.pilot_conversation?(conversation)
    end

    def configured_for?(message, conversation: message.conversation)
      return false unless configured_pilot?(conversation)

      scope = message.additional_attributes&.dig(DELIVERY_KEY, 'scope')
      return true if scope == scope_fingerprint

      Ryze::OutgoingEditEligibility.direct_inbox_enabled? && legacy_pilot_conversation?(conversation) &&
        scope == hmac_scope(ENV.values_at(*SCOPE_KEYS))
    end

    def bridge_user?(user)
      user.is_a?(User) && user.id == bridge_user_id
    end

    def bridge_user_id
      id = Integer(ENV.fetch('RYZE_NATIVE_BRIDGE_USER_ID', ''), 10, exception: false)
      id if id&.positive?
    end

    def direct?(message)
      message.additional_attributes&.key?(DELIVERY_KEY)
    end

    def pending?(message)
      message.additional_attributes&.dig(DELIVERY_KEY, 'state').in?(%w[queued sending])
    end

    def confirmed?(message)
      message.additional_attributes&.dig(DELIVERY_KEY, 'state') == 'confirmed'
    end

    def native_mirror?(message)
      message.additional_attributes&.fetch(MIRROR_KEY, false) == true
    end

    def provider_id?(value)
      value.is_a?(String) && value.match?(PROVIDER_ID)
    end

    def prepare(message, extra = {})
      delivery = { 'state' => 'queued', 'scope' => scope_fingerprint, 'attempt' => 1 }.merge(extra)
      message.additional_attributes = (message.additional_attributes || {}).merge(DELIVERY_KEY => delivery)
    end

    def prepare_sticker(message, pack_name:, pack_publisher:)
      prepare(message, 'kind' => 'sticker', 'pack_name' => pack_name, 'pack_publisher' => pack_publisher)
    end

    def enqueue(message_id, attempt)
      timeout = Ryze::OutboundDeliveryTimeoutJob.set(wait: SEND_DEADLINE).perform_later(message_id, attempt)
      timeout && Ryze::DeliverOutboundMessageJob.perform_later(message_id, attempt)
    end

    def confirm_event!(inbox:, event:, pilot_chat_id: nil)
      return :ignored unless provider_id?(event.source_id)

      message = Ryze::OutboundMessageCorrelation.find_tracked_message(inbox, event.tracking_source)
      return :ignored unless confirmable_event_message?(message, event, pilot_chat_id)

      message_type = event.respond_to?(:message_type) ? event.message_type : 'text'
      Ryze::OutboundMessageCorrelation.new(message).confirm!(event.source_id, event.tracking_source, event.content, message_type: message_type)
    end

    def confirmable_event_message?(message, event, pilot_chat_id)
      return false unless message && direct?(message) && configured_for?(message)

      chat_jid = Ryze::OutgoingEditEligibility.conversation_jid(message.conversation)
      return false unless chat_jid && event.chat_ids.include?(chat_jid)

      Ryze::OutgoingEditEligibility.direct_inbox_enabled? || event.chat_ids.include?(pilot_chat_id)
    end

    def retry_rejected!(message)
      new(message).retry_rejected!
    end

    private

    def scope_fingerprint
      values = Ryze::OutgoingEditEligibility.direct_inbox_enabled? ? [*ENV.values_at(*DIRECT_SCOPE_KEYS), 'direct_inbox'] : ENV.values_at(*SCOPE_KEYS)
      hmac_scope(values)
    end

    def legacy_pilot_conversation?(conversation)
      Ryze::OutgoingEditEligibility::PILOT_CONFIG_KEYS.all? { |key| ENV.fetch(key, nil).present? } &&
        conversation.display_id == Integer(ENV.fetch('RYZE_EDIT_CONVERSATION_ID'), 10, exception: false) &&
        Ryze::OutgoingEditEligibility.conversation_jid(conversation) == ENV.fetch('RYZE_PILOT_CHAT_JID')
    end

    def hmac_scope(values)
      key = Rails.application.key_generator.generate_key('ryze outbound delivery scope')
      OpenSSL::HMAC.hexdigest('SHA256', key, values.join("\0"))
    end
  end

  def initialize(message)
    @message = message
    @correlation = Ryze::OutboundMessageCorrelation.new(message)
  end

  def perform(attempt)
    return unless claim_send!(attempt)

    chat_jid = Ryze::OutgoingEditEligibility.conversation_jid(@message.conversation)
    return finish_attempt(attempt, 'rejected') unless chat_jid

    response = post_provider_message(chat_jid)
    return finish_attempt(attempt, 'rejected', error_code: sticker_delivery? ? 'ryze_sticker_public_url_unavailable' : nil) unless response

    handle_response(response, attempt)
  rescue Ryze::Client::ConnectionError, JSON::ParserError
    finish_attempt(attempt, 'unknown')
  end

  def expire!(attempt)
    @message.with_lock do
      next unless matching_attempt?(attempt) && %w[queued sending].include?(delivery['state'])

      fail_delivery!(delivery['state'] == 'queued' ? 'rejected' : 'unknown')
    end
  end

  def retry_rejected!
    attempt = queue_retry
    return false unless attempt
    return true if self.class.enqueue(@message.id, attempt)

    expire!(attempt)
    false
  end

  private

  def queue_retry
    @message.with_lock do
      next unless delivery&.fetch('state') == 'rejected' && !@message.deleted && self.class.configured_for?(@message)

      attempt = delivery['attempt'] + 1
      @message.update!(additional_attributes: attributes_with_state('queued', attempt: attempt), status: :sent, external_error: nil)
      attempt
    end
  end

  def claim_send!(attempt)
    @message.with_lock do
      next false unless matching_attempt?(attempt) && delivery['state'] == 'queued'

      unless self.class.configured_for?(@message)
        fail_delivery!('rejected')
        next false
      end

      @message.update!(additional_attributes: attributes_with_state('sending'))
    end
  end

  def matching_attempt?(attempt)
    delivery&.fetch('attempt') == attempt && !@message.deleted
  end

  def sticker_delivery?
    delivery&.fetch('kind', nil) == 'sticker' || @message.sticker?
  end

  def post_provider_message(chat_jid)
    if sticker_delivery?
      return Ryze::OutboundStickerDelivery.new(@message, delivery: delivery, tracking_source: @correlation.tracking_source).post(chat_jid)
    end

    Ryze::Client.new(instance: ENV.fetch('RYZE_INSTANCE_NAME'), token: ENV.fetch('RYZE_EDIT_API_TOKEN'))
                .post('message/text', { number: chat_jid, message: @message.webhook_content, source: @correlation.tracking_source })
  end

  def handle_response(response, attempt)
    body = JSON.parse(response.body.to_s)
    return finish_attempt(attempt, 'unknown') unless body.is_a?(Hash)

    data = Ryze::OutboundStickerDelivery.accepted_response_data(response, body, conversation: @message.conversation, sticker: sticker_delivery?)
    message_type = sticker_delivery? ? data&.fetch('messageType', nil) : 'text'
    return if data && @correlation.confirm!(data['messageId'], data['source'], data['content'], message_type: message_type) == :confirmed

    state, error_code = Ryze::OutboundStickerDelivery.rejection_outcome(response, body)
    finish_attempt(attempt, state, error_code: error_code)
  end

  def finish_attempt(attempt, state, error_code: nil)
    @message.with_lock do
      fail_delivery!(state, error_code: error_code) if matching_attempt?(attempt) && delivery['state'] == 'sending'
    end
  end

  def fail_delivery!(state, error_code: nil)
    error = error_code || (state == 'rejected' ? 'ryze_delivery_failed' : 'ryze_delivery_unknown')
    @message.update!(additional_attributes: attributes_with_state(state), status: :failed, external_error: error)
  end

  def delivery
    @message.additional_attributes&.fetch(DELIVERY_KEY, nil)
  end

  def attributes_with_state(state, attempt: delivery['attempt'])
    @message.additional_attributes.merge(DELIVERY_KEY => delivery.merge('state' => state, 'attempt' => attempt))
  end
end
