class Psr::ApplyRefCodeAttributionJob < ApplicationJob
  queue_as :default

  REF_CODE_VALUE = /\A[A-Z0-9]{4,12}\z/
  PROVISIONAL_CONFIDENCE = 90
  AD_CONFLICT_WINDOW = 5.minutes

  def perform(message_id, ref_code)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    message = Message.find_by(id: message_id)
    return unless Psr::MessageEligibility.eligible_message?(message)

    normalized_code = ref_code.to_s.strip.upcase
    return unless normalized_code.match?(REF_CODE_VALUE)

    conversation = message.conversation
    existing = conversation.psr_conversation_attribution
    return enqueue_enrichment(conversation, normalized_code, message) if earlier_ad_payload?(existing, message)
    return unless apply_lead_attribution(conversation, normalized_code, message)

    record_structured_attribution(conversation, normalized_code, message, existing)
    enqueue_enrichment(conversation, normalized_code, message)
  end

  private

  def enqueue_enrichment(conversation, normalized_code, message)
    contact = conversation.contact
    return unless contact

    Psr::EnrichRefCodeJob.perform_later(contact.id, conversation.id, normalized_code, message.created_at.utc.iso8601)
  end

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

  def record_structured_attribution(conversation, normalized_code, message, existing)
    return if earlier_ad_payload?(existing, message)

    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: initial_confidence,
      attributes: {
        origin_channel: 'tracked_link',
        ref_code: normalized_code,
        message_at: message.created_at,
        evidence: build_evidence(normalized_code, message, existing)
      }
    )
  end

  def earlier_ad_payload?(existing, message)
    return false unless existing&.resolution_method == 'ad_payload' && existing.message_at.present?

    (message.created_at - existing.message_at) > AD_CONFLICT_WINDOW
  end

  def initial_confidence
    Psr::TrackClient.enabled? ? PROVISIONAL_CONFIDENCE : nil
  end

  def build_evidence(normalized_code, message, existing)
    evidence = {
      'layer' => 'ref_code',
      'ref_code' => normalized_code,
      'message_id' => message.id
    }
    evidence['ref_code_verified'] = false if Psr::TrackClient.enabled?
    evidence['ad_conflict'] = true if existing&.resolution_method == 'ad_payload'
    evidence
  end
end
