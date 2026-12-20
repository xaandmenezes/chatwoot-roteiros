class V2::Reports::TrackingAudit::QualityAnalyzer
  include V2::Reports::Attribution::FieldNodes

  AUTOMATIC_METHODS = V2::Reports::TrackingAudit::AlignmentAnalyzer::AUTOMATIC_METHODS

  def initialize(scoped_conversations:, layer_counts:, sample_limit:)
    @scoped_conversations = scoped_conversations
    @layer_counts = layer_counts
    @sample_limit = sample_limit
  end

  def build
    metrics = compute_metrics
    {
      metrics: metrics,
      conflict_samples: build_conflict_samples(metrics[:conflicting_signals_count]),
      unverified_ref_samples: build_unverified_ref_samples(metrics[:unverified_ref_code_count])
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
    counts = fetch_quality_counts(tracked)
    ref_metrics = build_ref_metrics(counts)

    {
      automatic_origin_count: automatic_origin_count,
      declared_only_count: layer_counts.fetch('tag_map', 0),
      **ref_metrics,
      with_campaign_count: counts[:with_campaign],
      campaign_coverage_rate: percentage(counts[:with_campaign], tracked),
      with_creative_count: counts[:with_creative],
      creative_coverage_rate: percentage(counts[:with_creative], tracked),
      conflicting_signals_count: counts[:conflicting_signals]
    }
  end

  def fetch_quality_counts(tracked)
    keys = %i[verified unverified generic with_campaign with_creative conflicting_signals]
    return keys.index_with(0) unless tracked.positive?

    raw = tracked_scope.unscope(:order).pick(*quality_aggregate_nodes)
    values = raw ? raw.map(&:to_i) : Array.new(keys.size, 0)
    keys.zip(values).to_h
  end

  def quality_aggregate_nodes
    ref_code_aggregate_nodes + coverage_aggregate_nodes
  end

  def ref_code_aggregate_nodes
    ref_code = attr_table[:resolution_method].eq('ref_code')
    verified_node = json_text_node(attr_table, :evidence, 'ref_code_verified')

    [
      sum_when(ref_code.and(verified_node.eq('true'))),
      sum_when(ref_code.and(verified_node.eq('false'))),
      sum_when(ref_code.and(attr_table[:origin_label].eq('Link rastreado')))
    ]
  end

  def coverage_aggregate_nodes
    [
      sum_when(present_node(:campaign_label).or(present_node(:utm_campaign))),
      sum_when(present_node(:content_label).or(present_node(:utm_content)).or(present_node(:ad_title))),
      sum_when(conflict_predicate)
    ]
  end

  def sum_when(predicate)
    case_node = Arel::Nodes::Case.new.when(predicate).then(1).else(0)
    Arel::Nodes::NamedFunction.new('SUM', [case_node])
  end

  def build_ref_metrics(counts)
    ref_total = layer_counts.fetch('ref_code', 0)

    {
      verified_ref_code_count: counts[:verified],
      unverified_ref_code_count: counts[:unverified],
      unchecked_ref_code_count: [ref_total - counts[:verified] - counts[:unverified], 0].max,
      ref_code_verification_rate: percentage(counts[:verified], ref_total),
      generic_tracked_link_count: counts[:generic]
    }
  end

  def automatic_origin_count
    AUTOMATIC_METHODS.sum { |method| layer_counts.fetch(method, 0) }
  end

  def tracked_total
    layer_counts.values.sum - layer_counts.fetch('unknown', 0)
  end

  def conflict_predicate
    ad_conflict = json_text_node(attr_table, :evidence, 'ad_conflict').eq('true')
    timing_anomaly = json_text_node(attr_table, :evidence, 'timing_anomaly').eq('true')
    ad_conflict.or(timing_anomaly)
  end

  def unverified_ref_scope
    verified_node = json_text_node(attr_table, :evidence, 'ref_code_verified')
    ref_code_scope.where(verified_node.eq('false'))
  end

  def build_conflict_samples(count)
    return [] unless count.positive?

    load_samples(tracked_scope.where(conflict_predicate)).map { |conversation| serialize_conflict(conversation) }
  end

  def build_unverified_ref_samples(count)
    return [] unless count.positive?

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
