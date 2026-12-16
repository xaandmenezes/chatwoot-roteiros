class Psr::AttributionBackfill::CandidateResolver
  REF_CODE_VALUE = Psr::ApplyRefCodeAttributionJob::REF_CODE_VALUE

  Candidate = Data.define(:resolution_method, :confidence, :attributes, :remote_payload)
  Metadata = Data.define(:passeio, :travel_month)

  def initialize(account:, include_contact_labels: false)
    @account = account
    @include_contact_labels = include_contact_labels
    @tag_origin_resolver = Psr::TagOriginResolver.new(account: account)
    @metadata_mappings = load_metadata_mappings
  end

  def resolve(conversation:, chunk_data:)
    resolve_ref_code(conversation, chunk_data) ||
      resolve_ad_payload(conversation, chunk_data) ||
      resolve_text_rule(conversation, chunk_data) ||
      resolve_tag_map(conversation, chunk_data)
  end

  def resolve_metadata(conversation:, chunk_data:)
    conv_labels = normalize_labels(chunk_data.conversation_labels[conversation.id])
    contact_labels = contact_labels_for(conversation, chunk_data)
    Metadata.new(
      passeio: lookup_metadata('passeio', conv_labels, contact_labels),
      travel_month: lookup_metadata('travel_month', conv_labels, contact_labels)
    )
  end

  private

  def resolve_ref_code(conversation, chunk_data)
    ref_info = extract_ref_code_info(conversation, chunk_data)
    return nil unless ref_info

    Candidate.new(
      resolution_method: 'ref_code',
      confidence: confidence_for('ref_code'),
      attributes: ref_code_attributes(ref_info),
      remote_payload: { type: :ref_code, code: ref_info[:code], message_at: ref_info[:message_at] }
    )
  end

  def extract_ref_code_info(conversation, chunk_data)
    msg_match = chunk_data.ref_code_messages[conversation.id]
    code = resolve_ref_code_value(conversation, msg_match)
    return nil if code.blank?

    {
      code: code,
      message_id: msg_match&.dig(:message_id),
      message_at: resolve_ref_message_at(conversation, msg_match, chunk_data)
    }
  end

  def resolve_ref_code_value(conversation, msg_match)
    raw = conversation.custom_attributes.is_a?(Hash) ? conversation.custom_attributes['session_ref_code'] : nil
    normalize_ref_code(raw) || msg_match&.dig(:code)
  end

  def resolve_ref_message_at(conversation, msg_match, chunk_data)
    first_msg = chunk_data.first_inbound_messages[conversation.id]
    msg_match&.dig(:created_at) || first_msg&.created_at || conversation.created_at
  end

  def normalize_ref_code(raw)
    code = raw.to_s.strip.upcase
    code if code.match?(REF_CODE_VALUE)
  end

  def ref_code_attributes(ref_info)
    {
      origin_channel: 'tracked_link',
      ref_code: ref_info[:code],
      message_at: ref_info[:message_at],
      evidence: {
        'layer' => 'ref_code',
        'ref_code' => ref_info[:code],
        'message_id' => ref_info[:message_id],
        'backfill' => true
      }.compact
    }
  end

  def resolve_ad_payload(conversation, chunk_data)
    extracted = Psr::AttributionBackfill::AdPayloadExtractor.extract(
      conversation: conversation,
      first_msg: chunk_data.first_inbound_messages[conversation.id]
    )
    return nil unless extracted

    Candidate.new(
      resolution_method: 'ad_payload',
      confidence: confidence_for('ad_payload'),
      attributes: extracted[:attributes],
      remote_payload: extracted[:remote_payload]
    )
  end

  def resolve_text_rule(conversation, chunk_data)
    first_msg = chunk_data.first_inbound_messages[conversation.id]
    return nil if first_msg.nil? || first_msg.content.blank?
    return nil if first_msg.content.to_s.match?(Messages::MessageBuilder::REF_CODE_PATTERN)

    match = Psr::TextRuleMatcher.match(first_msg.content)
    return nil unless match

    Candidate.new(
      resolution_method: 'attribution_rule',
      confidence: confidence_for('attribution_rule'),
      attributes: text_rule_attributes(first_msg, match),
      remote_payload: nil
    )
  end

  def text_rule_attributes(message, match)
    {
      origin_channel: match.rule_type == 'text_marker' ? 'meta_ads' : (match.source.presence || 'attribution_rule'),
      utm_source: match.source, utm_medium: match.medium, utm_campaign: match.campaign,
      utm_content: match.content, passeio: match.passeio, message_at: message.created_at,
      evidence: {
        'layer' => 'attribution_rule', 'rule_name' => match.name, 'rule_type' => match.rule_type,
        'match_mode' => match.match_mode, 'pattern' => match.pattern, 'message_id' => message.id, 'backfill' => true
      }.compact
    }
  end

  def resolve_tag_map(conversation, chunk_data)
    resolved = resolve_origin_from_labels(conversation, chunk_data)
    return nil unless resolved

    first_msg = chunk_data.first_inbound_messages[conversation.id]
    Candidate.new(
      resolution_method: 'tag_map',
      confidence: confidence_for('tag_map'),
      attributes: tag_map_attributes(conversation, first_msg, resolved),
      remote_payload: nil
    )
  end

  def resolve_origin_from_labels(conversation, chunk_data)
    conv_labels = chunk_data.conversation_labels[conversation.id] || []
    resolved = @tag_origin_resolver.resolve(conv_labels)
    return resolved if resolved || !@include_contact_labels

    @tag_origin_resolver.resolve(chunk_data.contact_labels[conversation.contact_id] || [])
  end

  def tag_map_attributes(conversation, first_msg, resolved)
    {
      origin_channel: resolved.origin_channel, origin_label: resolved.origin_label,
      utm_source: resolved.source, utm_medium: resolved.medium,
      message_at: first_msg&.created_at || conversation.created_at,
      evidence: {
        'layer' => 'tag_map', 'tag' => resolved.tag, 'canonical_label' => resolved.origin_label, 'backfill' => true
      }.compact
    }
  end

  def confidence_for(method)
    Psr::ConversationAttribution::CONFIDENCE_BY_METHOD.fetch(method)
  end

  def load_metadata_mappings
    @account.psr_label_mappings.active
            .where(mapping_type: %w[passeio travel_month])
            .order(priority: :asc, id: :asc)
            .group_by(&:mapping_type)
  end

  def lookup_metadata(mapping_type, conv_labels, contact_labels)
    mappings = @metadata_mappings[mapping_type] || []
    find_canonical(mappings, conv_labels) || find_canonical(mappings, contact_labels)
  end

  def find_canonical(mappings, labels)
    return nil if labels.empty?

    mappings.find { |mapping| labels.include?(mapping.label_title) }&.canonical_value
  end

  def contact_labels_for(conversation, chunk_data)
    return Set.new unless @include_contact_labels && conversation.contact_id.present?

    normalize_labels(chunk_data.contact_labels[conversation.contact_id])
  end

  def normalize_labels(labels)
    Array(labels).map { |label| label.to_s.strip.downcase }.compact_blank.to_set
  end
end
