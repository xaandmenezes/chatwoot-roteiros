class V2::Reports::TrackingAudit::QualityAnalyzer
  include V2::Reports::Attribution::FieldNodes

  AUTOMATIC_METHODS = V2::Reports::TrackingAudit::AlignmentAnalyzer::AUTOMATIC_METHODS

  def initialize(scoped_conversations:, layer_counts:, sample_limit:)
    @scoped_conversations = scoped_conversations
    @layer_counts = layer_counts
    @sample_limit = sample_limit
  end

  def build
    {
      metrics: compute_metrics,
      conflict_samples: build_conflict_samples,
      unverified_ref_samples: build_unverified_ref_samples
    }
  end

  private

  attr_reader :scoped_conversations, :layer_counts, :sample_limit

  def attr_table
    Psr::ConversationAttribution.arel_table
  end

  def tracked_scope
    @tracked_scope ||= scoped_conversations.where(attr_table[:id].not_eq(nil))
  end

  def ref_code_scope
    @ref_code_scope ||= scoped_conversations.where(attr_table[:resolution_method].eq('ref_code'))
  end

  def compute_metrics
    tracked = tracked_total
    ref_counts = compute_ref_counts
    campaign_count = count_with_campaign
    creative_count = count_with_creative

    {
      automatic_origin_count: automatic_origin_count,
      declared_only_count: layer_counts.fetch('tag_map', 0),
      **ref_counts,
      with_campaign_count: campaign_count,
      campaign_coverage_rate: percentage(campaign_count, tracked),
      with_creative_count: creative_count,
      creative_coverage_rate: percentage(creative_count, tracked),
      conflicting_signals_count: conflict_scope.count
    }
  end

  def automatic_origin_count
    AUTOMATIC_METHODS.sum { |method| layer_counts.fetch(method, 0) }
  end

  def tracked_total
    layer_counts.values.sum - layer_counts.fetch('unknown', 0)
  end

  def compute_ref_counts
    ref_total = layer_counts.fetch('ref_code', 0)
    verified_node = json_text_node(attr_table, :evidence, 'ref_code_verified')
    verified = ref_code_scope.where(verified_node.eq('true')).count
    unverified = ref_code_scope.where(verified_node.eq('false')).count
    generic = ref_code_scope.where(attr_table[:origin_label].eq('Link rastreado')).count

    {
      verified_ref_code_count: verified,
      unverified_ref_code_count: unverified,
      unchecked_ref_code_count: [ref_total - verified - unverified, 0].max,
      ref_code_verification_rate: percentage(verified, ref_total),
      generic_tracked_link_count: generic
    }
  end

  def count_with_campaign
    tracked_scope.where(present_node(:campaign_label).or(present_node(:utm_campaign))).count
  end

  def count_with_creative
    predicate = present_node(:content_label).or(present_node(:utm_content)).or(present_node(:ad_title))
    tracked_scope.where(predicate).count
  end

  def conflict_scope
    ad_conflict = json_text_node(attr_table, :evidence, 'ad_conflict').eq('true')
    timing_anomaly = json_text_node(attr_table, :evidence, 'timing_anomaly').eq('true')
    tracked_scope.where(ad_conflict.or(timing_anomaly))
  end

  def unverified_ref_scope
    verified_node = json_text_node(attr_table, :evidence, 'ref_code_verified')
    ref_code_scope.where(verified_node.eq('false'))
  end

  def build_conflict_samples
    load_samples(conflict_scope).map { |conversation| serialize_conflict(conversation) }
  end

  def build_unverified_ref_samples
    load_samples(unverified_ref_scope).map { |conversation| serialize_unverified_ref(conversation) }
  end

  def load_samples(scope)
    scope.includes(:contact, :inbox, :assignee, :psr_conversation_attribution)
         .reorder(created_at: :desc, id: :desc)
         .limit(sample_limit)
  end

  def serialize_conflict(conversation)
    attribution = conversation.psr_conversation_attribution
    evidence = attribution&.evidence.is_a?(Hash) ? attribution.evidence : {}
    base_sample(conversation, attribution).merge(
      ad_conflict: evidence['ad_conflict'] == true,
      timing_anomaly: evidence['timing_anomaly'] == true,
      subsequent_ref_code: evidence['subsequent_ref_code']
    )
  end

  def serialize_unverified_ref(conversation)
    attribution = conversation.psr_conversation_attribution
    base_sample(conversation, attribution).merge(
      ref_code: attribution&.ref_code
    )
  end

  def base_sample(conversation, attribution)
    {
      id: conversation.id,
      display_id: conversation.display_id,
      contact_name: conversation.contact&.name,
      inbox_name: conversation.inbox&.name,
      assignee_name: conversation.assignee&.name,
      created_at: conversation.created_at.to_i,
      origin_label: attribution&.origin_label,
      resolution_method: attribution&.resolution_method,
      confidence: attribution&.confidence
    }
  end

  def present_node(column)
    attr_table[column].not_eq(nil).and(attr_table[column].not_eq(''))
  end

  def percentage(numerator, denominator)
    return 0.0 unless denominator.positive?

    ((numerator.to_f / denominator) * 100).round(2)
  end
end
