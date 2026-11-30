class Psr::ApplyRefCodeAttributionJob < ApplicationJob
  queue_as :default

  REF_CODE_VALUE = /\A[A-Z0-9]{4,12}\z/

  def perform(message_id, ref_code)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    message = Message.find_by(id: message_id)
    return unless eligible_message?(message)

    normalized_code = ref_code.to_s.strip.upcase
    return unless normalized_code.match?(REF_CODE_VALUE)

    conversation = message.conversation
    attribution = {
      origin_channel: 'tracked_link',
      ref_code: normalized_code,
      touched_at: message.created_at.utc.iso8601
    }

    performed = Psr::LeadAttributionService.new(
      contact: conversation.contact,
      conversation: conversation,
      attribution: attribution
    ).perform
    return unless performed

    contact = conversation.contact
    Psr::EnrichRefCodeJob.perform_later(contact.id, conversation.id, normalized_code) if contact
  end

  private

  def eligible_message?(message)
    return false unless incoming_api_message?(message)

    conversation = message.conversation
    conversation.present? && !group_conversation?(conversation)
  end

  def incoming_api_message?(message)
    return false unless message.present? && !message.private? && !message.historical_import?

    message.incoming? && matching_ryze_inbox?(message.inbox)
  end

  def matching_ryze_inbox?(inbox)
    return false unless inbox&.api?

    configured = Integer(ENV.fetch('RYZE_INBOX_ID', ''), 10, exception: false)
    configured.nil? || !configured.positive? || inbox.id == configured
  end

  def group_conversation?(conversation)
    return true if Ryze::GroupConversations.group?(conversation)

    jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
    source_id = conversation.contact_inbox&.source_id
    identifier = conversation.contact&.identifier
    [jid, source_id, identifier].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
  end
end
