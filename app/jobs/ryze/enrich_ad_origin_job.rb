class Ryze::EnrichAdOriginJob < ApplicationJob
  queue_as :default

  MAX_STRING_LENGTH = 500

  CONTACT_FIELDS = {
    'lead_origin_source' => 'source',
    'lead_origin_medium' => 'medium',
    'lead_origin_campaign' => 'campaign',
    'lead_origin_content' => 'content'
  }.freeze

  CONVERSATION_FIELDS = {
    'session_origin_source' => 'source',
    'session_origin_medium' => 'medium',
    'session_origin_campaign' => 'campaign',
    'session_origin_content' => 'content'
  }.freeze

  retry_on Psr::TrackClient::ConnectionError,
           wait: ->(executions) { [30, 120, 300][executions - 1] || 300 },
           attempts: 3 do |_job, error|
    Rails.logger.warn("Ryze track_psr ad enrichment gave up (#{error.class})")
  end

  def perform(contact_id, conversation_id, attribution, message_text = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    attrs = attribution.to_h.stringify_keys
    ad = { 'sourceUrl' => attrs['ad_url'], 'sourceId' => attrs['ad_id'] }.compact_blank
    effective_text = resolve_message_text(message_text, conversation_id)
    return if ad.empty? && effective_text.blank?

    result = fetch_enrichment(ad, effective_text)
    return unless result

    fill_contact!(contact_id, attrs, result)
    conversation = fill_conversation!(conversation_id, attrs, result)
    return unless conversation

    enrich_structured_attribution!(conversation, attrs, result)
    record_touch(conversation, attrs, result)
  end

  private

  def resolve_message_text(message_text, conversation_id)
    direct = message_text.to_s.strip.presence
    return direct if direct

    conversation = Conversation.find_by(id: conversation_id)
    return nil unless conversation

    msg_id = conversation.psr_conversation_attribution&.evidence&.dig('message_id')
    msg = msg_id ? conversation.messages.find_by(id: msg_id) : conversation.messages.incoming.where(private: false).reorder(:id).first
    msg&.content.to_s.strip.presence
  end

  def fetch_enrichment(ad_payload, effective_text)
    remote = ad_payload.present? ? Psr::TrackClient.new.ad_enrichment(ad_payload, text: effective_text) : nil
    return remote if remote.is_a?(Hash) && remote['matched'] == true

    fallback_from_text(effective_text)
  end

  def fallback_from_text(effective_text)
    text_match = Psr::TextRuleMatcher.match_ctwa(effective_text)
    return nil unless text_match

    {
      'matched' => true,
      'source' => text_match.source,
      'medium' => text_match.medium,
      'campaign' => text_match.campaign,
      'content' => text_match.content,
      'target_category' => text_match.passeio,
      'text_rule' => { 'name' => text_match.name, 'rule_type' => text_match.rule_type, 'pattern' => text_match.pattern }
    }
  end

  def fill_contact!(contact_id, attribution, result)
    Contact.transaction do
      contact = Contact.lock.find_by(id: contact_id)
      enrich_contact!(contact, attribution, result) if contact
    end
  end

  def enrich_contact!(contact, attribution, result)
    attributes = contact.custom_attributes || {}
    return unless attributes['lead_origin_channel'] == 'meta_ads'
    return unless same_identity?(attributes, 'lead_ad_id', 'lead_ctwa_clid', attribution)

    changes = overwritten_values(attributes, CONTACT_FIELDS, result)
    contact.update!(custom_attributes: attributes.merge(changes)) if changes.present?
  end

  def fill_conversation!(conversation_id, attribution, result)
    Conversation.transaction do
      conversation = Conversation.lock.find_by(id: conversation_id)
      enrich_conversation!(conversation, attribution, result) if conversation
    end
  end

  def enrich_conversation!(conversation, attribution, result)
    attributes = conversation.custom_attributes || {}
    return unless attributes['session_origin_channel'] == 'meta_ads'
    return unless same_identity?(attributes, 'session_ad_id', 'session_ctwa_clid', attribution)

    changes = overwritten_values(attributes, CONVERSATION_FIELDS, result)
    conversation.update!(custom_attributes: attributes.merge(changes)) if changes.present?
    conversation
  end

  def enrich_structured_attribution!(conversation, attribution, result)
    existing = conversation.psr_conversation_attribution
    return if existing&.resolution_method == 'ad_payload' && !same_structured_identity?(existing, attribution)

    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      allow_same_tier_update: existing&.resolution_method == 'ad_payload',
      attributes: structured_attributes(conversation, attribution, result, existing)
    )
  end

  def same_structured_identity?(existing, attribution)
    return existing.ad_id.blank? && existing.ctwa_clid.blank? if url_only_attribution?(attribution)

    [[existing.ad_id, attribution['ad_id']], [existing.ctwa_clid, attribution['ctwa_clid']]].any? do |stored, incoming|
      stored.present? && incoming.present? && stored.to_s == incoming.to_s
    end
  end

  def structured_attributes(conversation, attribution, result, existing)
    {
      origin_channel: 'meta_ads',
      utm_source: result['source'].presence,
      utm_medium: result['medium'].presence,
      utm_campaign: result['campaign'].presence,
      utm_content: result['content'].presence,
      passeio: result['target_category'].presence,
      clicked_at: result['clicked_at'].presence,
      message_at: existing&.message_at || attribution['touched_at'].presence || conversation.created_at,
      evidence: { 'layer' => 'ad_payload', 'url_rule' => result['url_rule'], 'text_rule' => result['text_rule'] }.compact
    }.merge(ad_identity_attributes(attribution))
  end

  def ad_identity_attributes(attribution)
    {
      ad_id: attribution['ad_id'].presence,
      ctwa_clid: attribution['ctwa_clid'].presence,
      ad_url: attribution['ad_url'].presence,
      ad_title: (attribution['origin_campaign'] unless attribution['origin_campaign'] == attribution['ad_id'])
    }
  end

  def record_touch(conversation, attribution, result)
    identity = attribution['ad_id'].presence || attribution['ctwa_clid'].presence || attribution['ad_url']
    label = result.dig('url_rule', 'name').presence || [result['campaign'], attribution['ad_id']].compact_blank.join(' · ')
    Psr::TouchHistoryRecorder.call(contact: conversation.contact, conversation: conversation, channel: 'meta_ads',
                                   identity: identity, label: label, occurred_at: touch_time(result, conversation))
  end

  def touch_time(result, conversation)
    result['clicked_at'].presence || result.dig('first_touch', 'at').presence || conversation.created_at
  end

  def same_identity?(attributes, ad_key, ctwa_key, attribution)
    return url_only_identity?(attributes, ad_key, ctwa_key) if url_only_attribution?(attribution)

    identity_pairs = [[attributes[ad_key], attribution['ad_id']], [attributes[ctwa_key], attribution['ctwa_clid']]]
    identity_pairs.any? { |stored, incoming| stored.present? && incoming.present? && stored.to_s == incoming.to_s }
  end

  def url_only_attribution?(attribution)
    attribution['ad_id'].blank? && attribution['ctwa_clid'].blank? && attribution['ad_url'].present?
  end

  def url_only_identity?(attributes, ad_key, ctwa_key)
    attributes[ad_key].blank? && attributes[ctwa_key].blank?
  end

  def overwritten_values(attributes, fields, result)
    fields.each_with_object({}) do |(target_key, source_key), changes|
      value = truncate_value(result[source_key])
      next unless value
      next if attributes[target_key].to_s == value

      changes[target_key] = value
    end
  end

  def truncate_value(value)
    return if value.blank?

    value.to_s.strip.first(MAX_STRING_LENGTH).presence
  end
end
