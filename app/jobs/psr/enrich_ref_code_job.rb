class Psr::EnrichRefCodeJob < ApplicationJob
  queue_as :default

  MAX_STRING_LENGTH = 500
  UNVERIFIED_CONFIDENCE = 50
  AD_CONFLICT_WINDOW = 5.minutes

  CONTACT_FIELDS = {
    'lead_origin_source' => 'source', 'lead_origin_medium' => 'medium',
    'lead_origin_campaign' => 'utm_campaign', 'lead_origin_content' => 'utm_content'
  }.freeze

  CONVERSATION_FIELDS = {
    'session_origin_source' => 'source', 'session_origin_medium' => 'medium',
    'session_origin_campaign' => 'utm_campaign', 'session_origin_content' => 'utm_content'
  }.freeze

  retry_on Psr::TrackClient::ConnectionError,
           wait: ->(executions) { [30, 120, 300][executions - 1] || 300 },
           attempts: 3 do |_job, error|
    Rails.logger.warn("PSR track_psr ref code enrichment gave up (#{error.class})")
  end

  def perform(contact_id, conversation_id, ref_code, message_at = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    normalized_code = ref_code.to_s.strip.upcase
    response = Psr::TrackClient.new.ref_code(normalized_code)
    return handle_unverified_code(conversation_id, normalized_code, response) unless found_response?(response)

    fill_contact!(contact_id, normalized_code, response)
    conversation, session_matched = fill_conversation!(conversation_id, normalized_code, response)
    return unless conversation

    structured_changed = enrich_structured_attribution!(conversation, normalized_code, response, message_at)
    record_touch(conversation, normalized_code, response) if session_matched || structured_changed
  end

  private

  def found_response?(response)
    response.is_a?(Hash) && response['found'] == true
  end

  def fill_contact!(contact_id, normalized_code, response)
    Contact.transaction do
      contact = Contact.lock.find_by(id: contact_id)
      enrich_contact!(contact, normalized_code, response) if contact
    end
  end

  def enrich_contact!(contact, normalized_code, response)
    attributes = contact.custom_attributes || {}
    return unless tracked_lead?(attributes, normalized_code)

    changes = blank_field_values(attributes, CONTACT_FIELDS, response)
    changes.merge!(first_touch_changes(attributes, response))
    contact.update!(custom_attributes: attributes.merge(changes)) if changes.present?
  end

  def fill_conversation!(conversation_id, normalized_code, response)
    Conversation.transaction do
      conversation = Conversation.lock.find_by(id: conversation_id)
      return [nil, false] unless conversation

      [conversation, enrich_conversation!(conversation, normalized_code, response)]
    end
  end

  def enrich_conversation!(conversation, normalized_code, response)
    attributes = conversation.custom_attributes || {}
    return false unless tracked_session?(attributes, normalized_code)

    changes = blank_field_values(attributes, CONVERSATION_FIELDS, response)
    conversation.update!(custom_attributes: attributes.merge(changes)) if changes.present?
    true
  end

  def handle_unverified_code(conversation_id, normalized_code, response)
    return unless response.is_a?(Hash) && response['found'] == false

    conversation = Conversation.find_by(id: conversation_id)
    existing = conversation&.psr_conversation_attribution
    return unless unverified_ref_target?(existing, normalized_code)

    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: UNVERIFIED_CONFIDENCE,
      allow_same_tier_update: true,
      attributes: { evidence: { 'track_psr_checked' => true, 'ref_code_verified' => false } }
    )
  end

  def unverified_ref_target?(existing, normalized_code)
    return false unless existing&.resolution_method == 'ref_code' && existing.ref_code == normalized_code

    existing.evidence&.[]('ref_code_verified') != true
  end

  def enrich_structured_attribution!(conversation, normalized_code, response, message_at)
    existing = conversation.psr_conversation_attribution
    return false if different_ref_code?(existing, normalized_code)

    effective_message_at = resolve_effective_message_at(existing, conversation, response, message_at)
    return record_subsequent_ref_on_ad!(conversation, normalized_code) if earlier_ad_payload?(existing, effective_message_at)

    result = Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      allow_same_tier_update: existing&.resolution_method == 'ref_code',
      attributes: Psr::RefCodeAttributesBuilder.build(
        code: normalized_code, response: response, message_at: effective_message_at,
        extra_evidence: ad_conflict_evidence(existing)
      )
    )
    %i[updated upgraded].include?(result.status)
  end

  def resolve_effective_message_at(existing, conversation, response, message_at)
    parse_timestamp(message_at) || fallback_message_at(existing, conversation, response)
  end

  def fallback_message_at(existing, conversation, response)
    return parse_timestamp(response['clicked_at']) || conversation.last_activity_at || conversation.created_at if ad_payload_row?(existing)

    existing&.message_at || conversation.created_at
  end

  def ad_payload_row?(existing)
    existing&.resolution_method == 'ad_payload'
  end

  def ad_conflict_evidence(existing)
    ad_payload_row?(existing) ? { 'ad_conflict' => true } : {}
  end

  def different_ref_code?(existing, normalized_code)
    existing&.resolution_method == 'ref_code' && existing.ref_code.present? && existing.ref_code != normalized_code
  end

  def earlier_ad_payload?(existing, effective_message_at)
    return false unless ad_payload_row?(existing) && existing.message_at.present? && effective_message_at.present?

    (effective_message_at - existing.message_at) > AD_CONFLICT_WINDOW
  end

  def record_subsequent_ref_on_ad!(conversation, normalized_code)
    recorded = false
    conversation.with_lock do
      attribution = conversation.reload_psr_conversation_attribution
      next unless ad_payload_row?(attribution)

      updated_evidence = (attribution.evidence || {}).merge('subsequent_ref_code' => normalized_code, 'ad_conflict' => true)
      attribution.update!(evidence: updated_evidence)
      recorded = true
    end
    recorded
  end

  def record_touch(conversation, code, response)
    source = [response['source'], response['medium']].compact_blank.join(' / ')
    label = [source.presence, response['utm_campaign'], response.dig('route', 'name')].compact_blank.join(' · ')
    Psr::TouchHistoryRecorder.call(contact: conversation.contact, conversation: conversation, channel: 'tracked_link',
                                   identity: code, label: label, occurred_at: touch_time(response, conversation))
  end

  def touch_time(response, conversation)
    response['clicked_at'].presence || response.dig('first_touch', 'at').presence || conversation.created_at
  end

  def tracked_lead?(attributes, normalized_code)
    attributes['lead_origin_channel'] == 'tracked_link' &&
      attributes['lead_ref_code'].to_s.strip.upcase == normalized_code
  end

  def tracked_session?(attributes, normalized_code)
    attributes['session_origin_channel'] == 'tracked_link' &&
      attributes['session_ref_code'].to_s.strip.upcase == normalized_code
  end

  def first_touch_changes(attributes, response)
    value = truncate_value(response.dig('first_touch', 'at'))
    return {} unless value

    stored_raw = attributes['lead_first_touch_at']
    return { 'lead_first_touch_at' => value } if stored_raw.blank?

    incoming_time = parse_timestamp(value)
    stored_time = parse_timestamp(stored_raw)
    incoming_time && stored_time && incoming_time < stored_time ? { 'lead_first_touch_at' => value } : {}
  end

  def parse_timestamp(raw)
    return raw.in_time_zone if raw.respond_to?(:in_time_zone)
    return nil if raw.blank?

    Time.zone.parse(raw.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  def blank_field_values(attributes, fields, response)
    fields.each_with_object({}) do |(target_key, source_key), changes|
      next if attributes[target_key].present?

      value = field_value(source_key, response)
      changes[target_key] = value if value
    end
  end

  # `utm_campaign` is empty for most tracked links; the route name is the readable label the
  # backend already has, so it backs the campaign column instead of leaving it blank.
  def field_value(source_key, response)
    return truncate_value(response[source_key]) unless source_key == 'utm_campaign'

    truncate_value(response['utm_campaign']) || truncate_value(response.dig('route', 'name'))
  end

  def truncate_value(value)
    return if value.blank?

    value.to_s.strip.first(MAX_STRING_LENGTH).presence
  end
end
