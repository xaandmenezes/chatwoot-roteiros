class Psr::EnrichRefCodeJob < ApplicationJob
  queue_as :default

  MAX_STRING_LENGTH = 500

  CONTACT_FIELDS = {
    'lead_origin_source' => 'source',
    'lead_origin_medium' => 'medium',
    'lead_origin_campaign' => 'utm_campaign',
    'lead_origin_content' => 'utm_content'
  }.freeze

  CONVERSATION_FIELDS = {
    'session_origin_source' => 'source',
    'session_origin_medium' => 'medium',
    'session_origin_campaign' => 'utm_campaign',
    'session_origin_content' => 'utm_content'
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
    return unless response.is_a?(Hash) && response['found'] == true

    fill_contact!(contact_id, normalized_code, response)
    conversation = fill_conversation!(conversation_id, normalized_code, response)
    return unless conversation

    enrich_structured_attribution!(conversation, normalized_code, response, message_at)
    record_touch(conversation, normalized_code, response)
  end

  private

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
      enrich_conversation!(conversation, normalized_code, response) if conversation
    end
  end

  def enrich_conversation!(conversation, normalized_code, response)
    attributes = conversation.custom_attributes || {}
    return unless tracked_session?(attributes, normalized_code)

    changes = blank_field_values(attributes, CONVERSATION_FIELDS, response)
    conversation.update!(custom_attributes: attributes.merge(changes)) if changes.present?
    conversation
  end

  def enrich_structured_attribution!(conversation, normalized_code, response, message_at)
    existing = conversation.psr_conversation_attribution
    return if existing&.resolution_method == 'ref_code' && existing.ref_code.present? && existing.ref_code != normalized_code

    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      allow_same_tier_update: existing&.resolution_method == 'ref_code',
      attributes: structured_attributes(conversation, normalized_code, response, existing, message_at)
    )
  end

  def structured_attributes(conversation, normalized_code, response, existing, message_at)
    first_touch = response['first_touch'].is_a?(Hash) ? response['first_touch'] : {}

    route_and_utm_attributes(response, normalized_code)
      .merge(touch_timing_attributes(conversation, response, existing, message_at))
      .merge(first_touch_attributes(first_touch))
      .merge(evidence: ref_code_evidence(normalized_code, response))
  end

  def route_and_utm_attributes(response, normalized_code)
    route_name = response.dig('route', 'name').presence
    source = response['utm_source'].presence || response['source'].presence
    medium = response['utm_medium'].presence || response['medium'].presence

    {
      origin_channel: 'tracked_link',
      origin_label: Psr::AttributionLabels.origin_label_for(source: source, medium: medium, route_name: route_name, origin_channel: 'tracked_link'),
      route_name: route_name,
      route_slug: response.dig('route', 'slug').presence,
      ref_code: normalized_code,
      utm_source: response['utm_source'].presence,
      utm_medium: response['utm_medium'].presence,
      utm_campaign: response['utm_campaign'].presence,
      utm_content: response['utm_content'].presence,
      passeio: response['passeio'].presence
    }
  end

  def touch_timing_attributes(conversation, response, existing, message_at)
    {
      landing_path: response['landing_path'].presence,
      referrer: response['referrer'].presence,
      sticky_hit: response['utm_provenance'].to_s.downcase.include?('sticky'),
      clicked_at: response['clicked_at'].presence,
      message_at: parse_timestamp(message_at) || existing&.message_at || conversation.created_at
    }
  end

  def first_touch_attributes(first_touch)
    {
      first_touch_source: first_touch['utm_source'].presence,
      first_touch_medium: first_touch['utm_medium'].presence,
      first_touch_campaign: first_touch['utm_campaign'].presence,
      first_touch_referrer: first_touch['referrer'].presence,
      first_touch_landing_path: first_touch['landing_path'].presence,
      first_touch_at: first_touch['at'].presence
    }
  end

  def ref_code_evidence(normalized_code, response)
    {
      'layer' => 'ref_code',
      'ref_code' => normalized_code,
      'route_id' => response.dig('route', 'id'),
      'utm_provenance' => response['utm_provenance']
    }.compact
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
