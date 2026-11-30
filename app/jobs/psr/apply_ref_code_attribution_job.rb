class Psr::ApplyRefCodeAttributionJob < ApplicationJob
  queue_as :default

  REF_CODE_VALUE = /\A[A-Z0-9]{4,12}\z/

  def perform(message_id, ref_code)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    message = Message.find_by(id: message_id)
    return unless Psr::MessageEligibility.eligible_message?(message)

    normalized_code = ref_code.to_s.strip.upcase
    return unless normalized_code.match?(REF_CODE_VALUE)

    conversation = message.conversation
    performed = apply_lead_attribution(conversation, normalized_code, message)
    return unless performed

    record_structured_attribution(conversation, normalized_code, message)
    contact = conversation.contact
    Psr::EnrichRefCodeJob.perform_later(contact.id, conversation.id, normalized_code) if contact
  end

  private

  def apply_lead_attribution(conversation, normalized_code, message)
    Psr::LeadAttributionService.new(
      contact: conversation.contact,
      conversation: conversation,
      attribution: {
        origin_channel: 'tracked_link',
        ref_code: normalized_code,
        touched_at: message.created_at.utc.iso8601
      }
    ).perform
  end

  def record_structured_attribution(conversation, normalized_code, message)
    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: {
        origin_channel: 'tracked_link',
        ref_code: normalized_code,
        message_at: message.created_at,
        evidence: {
          'layer' => 'ref_code',
          'ref_code' => normalized_code,
          'message_id' => message.id
        }
      }
    )
  end
end
