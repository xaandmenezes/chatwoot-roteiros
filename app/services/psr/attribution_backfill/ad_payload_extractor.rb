class Psr::AttributionBackfill::AdPayloadExtractor
  def self.extract(conversation:, first_msg:)
    new(conversation: conversation, first_msg: first_msg).extract
  end

  def initialize(conversation:, first_msg:)
    @conversation = conversation
    @first_msg = first_msg
    @custom = hash_or_empty(conversation.custom_attributes)
    @referral = resolve_referral
  end

  def extract
    ad_ids = extract_ad_identifiers
    return nil if ad_ids.values.all?(&:blank?)

    text_match = Psr::TextRuleMatcher.match_ctwa(@first_msg&.content)
    {
      attributes: build_attributes(ad_ids, text_match),
      remote_payload: build_remote_payload(ad_ids)
    }
  end

  private

  def resolve_referral
    conv_ref = nested_hash(@conversation.additional_attributes, 'referral')
    return conv_ref if conv_ref.any?

    nested_hash(@first_msg&.content_attributes, 'referral')
  end

  def nested_hash(container, key)
    value = hash_or_empty(container)[key]
    value.is_a?(Hash) ? value : {}
  end

  def hash_or_empty(value)
    value.is_a?(Hash) ? value : {}
  end

  def extract_ad_identifiers
    {
      ad_id: first_present(@custom['session_ad_id'], @referral['source_id'], @referral['sourceId']),
      ad_url: first_present(@referral['source_url'], @referral['sourceUrl']),
      ctwa_clid: first_present(@custom['session_ctwa_clid'], @referral['ctwa_clid'], @referral['ctwaClid'])
    }
  end

  def first_present(*values)
    values.find(&:present?)
  end

  def build_attributes(ad_ids, text_match)
    {
      origin_channel: 'meta_ads',
      ad_id: ad_ids[:ad_id],
      ad_url: ad_ids[:ad_url],
      ctwa_clid: ad_ids[:ctwa_clid],
      ad_title: extract_ad_title(ad_ids[:ad_id]),
      message_at: @first_msg&.created_at || @conversation.created_at,
      evidence: build_evidence(text_match)
    }.merge(utm_attributes(text_match)).compact
  end

  def utm_attributes(text_match)
    {
      utm_source: custom_or_match('session_origin_source', text_match, :source),
      utm_medium: custom_or_match('session_origin_medium', text_match, :medium),
      utm_campaign: custom_or_match('session_origin_campaign', text_match, :campaign),
      utm_content: custom_or_match('session_origin_content', text_match, :content),
      passeio: text_match&.passeio
    }
  end

  def custom_or_match(custom_key, text_match, field)
    @custom[custom_key].presence || text_match&.public_send(field)
  end

  def extract_ad_title(ad_id)
    title = first_present(@referral['headline'], @referral['title'], @custom['session_origin_campaign'])
    title unless title.present? && title == ad_id
  end

  def build_evidence(text_match)
    text_rule = text_match ? { 'name' => text_match.name, 'rule_type' => text_match.rule_type, 'pattern' => text_match.pattern } : nil
    {
      'layer' => 'ad_payload',
      'message_id' => @first_msg&.id,
      'text_rule' => text_rule,
      'backfill' => true
    }.compact
  end

  def build_remote_payload(ad_ids)
    return nil if ad_ids[:ad_id].blank? && ad_ids[:ad_url].blank?

    {
      type: :ad_payload,
      ad_payload: { 'sourceUrl' => ad_ids[:ad_url], 'sourceId' => ad_ids[:ad_id] }.compact_blank,
      text: @first_msg&.content.to_s.strip.presence
    }
  end
end
