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

  def perform(contact_id, conversation_id, attribution)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    attribution = attribution.to_h.stringify_keys
    ad = { 'sourceUrl' => attribution['ad_url'], 'sourceId' => attribution['ad_id'] }.compact_blank
    return if ad.empty?

    result = Psr::TrackClient.new.ad_enrichment(ad)
    return unless result.is_a?(Hash) && result['matched'] == true

    fill_contact!(contact_id, attribution, result)
    conversation = fill_conversation!(conversation_id, attribution, result)
    record_touch(conversation, attribution, result) if conversation
  end

  private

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
