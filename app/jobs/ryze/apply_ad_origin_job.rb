class Ryze::ApplyAdOriginJob < ApplicationJob
  class RetryableLookupError < StandardError; end

  queue_as :default

  retry_on RetryableLookupError,
           wait: ->(executions) { [2, 5, 10, 20, 40, 60][executions - 1] || 60 },
           attempts: 6

  def perform(inbox_id, chat_ids, source_id, attribution, referral = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    inbox = Inbox.find_by(id: inbox_id)
    return unless inbox&.api?

    result = Ryze::ConversationResolver.new(inbox: inbox, chat_ids: chat_ids, source_id: source_id).resolve
    raise RetryableLookupError if retry_lookup?(result, source_id)

    performed = apply_lead_attribution(result, attribution, referral)
    return unless performed

    record_structured_attribution(result, source_id, attribution, referral)
    enqueue_enrichment(result, attribution)
  end

  private

  def retry_lookup?(result, source_id)
    return true if result&.conversation.blank?

    source_id.present? && result.message.blank? && executions < 6
  end

  def apply_lead_attribution(result, attribution, referral)
    Psr::LeadAttributionService.new(
      contact: result.contact || result.conversation.contact,
      conversation: result.conversation,
      message: result.message,
      attribution: attribution,
      referral: referral
    ).perform
  end

  def record_structured_attribution(result, source_id, attribution, referral)
    attrs = attribution.to_h.stringify_keys
    text_match = Psr::TextRuleMatcher.match_ctwa(result.message&.content)

    Psr::StructuredAttributionService.call(
      conversation: result.conversation,
      resolution_method: 'ad_payload',
      attributes: structured_attributes(result, source_id, attrs, referral, text_match)
    )
  end

  def structured_attributes(result, source_id, attrs, referral, text_match)
    text_or_origin_attributes(attrs, text_match)
      .merge(ad_identity_attributes(attrs, referral))
      .merge(
        origin_channel: 'meta_ads',
        message_at: result.message&.created_at || attrs['touched_at'],
        evidence: ad_evidence(source_id, result.message, text_match)
      )
  end

  def text_or_origin_attributes(attrs, text_match)
    {
      utm_source: text_match&.source || attrs['origin_source'],
      utm_medium: text_match&.medium || attrs['origin_medium'],
      utm_campaign: text_match&.campaign || attrs['origin_campaign'],
      utm_content: text_match&.content || attrs['origin_content'],
      passeio: text_match&.passeio
    }
  end

  def ad_identity_attributes(attrs, referral)
    {
      ad_id: attrs['ad_id'],
      ctwa_clid: attrs['ctwa_clid'],
      ad_url: attrs['ad_url'],
      ad_title: extract_ad_title(attrs, referral)
    }
  end

  def extract_ad_title(attrs, referral)
    headline = referral.is_a?(Hash) ? (referral['headline'] || referral[:headline]) : nil
    return headline if headline.present?

    campaign = attrs['origin_campaign']
    campaign unless campaign.blank? || campaign == attrs['ad_id']
  end

  def ad_evidence(source_id, message, text_match)
    evidence = { 'layer' => 'ad_payload', 'source_id' => source_id, 'message_id' => message&.id }.compact
    return evidence unless text_match

    evidence.merge('text_rule_fallback' => { 'name' => text_match.name, 'pattern' => text_match.pattern })
  end

  def enqueue_enrichment(result, attribution)
    contact = result.contact || result.conversation.contact
    Ryze::EnrichAdOriginJob.perform_later(contact.id, result.conversation.id, attribution) if contact
  end
end
