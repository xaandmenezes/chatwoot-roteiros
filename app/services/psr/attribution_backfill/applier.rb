class Psr::AttributionBackfill::Applier
  OUTCOME_DEFAULTS = {
    resolution_method: nil, remote_status: :skipped, remote_candidate: false,
    metadata_eligible: false, metadata_updated: false
  }.freeze

  Outcome = Data.define(:action, *OUTCOME_DEFAULTS.keys)

  def initialize(config:, remote_enricher:, snapshot_store: nil)
    @config = config
    @remote_enricher = remote_enricher
    @snapshot_store = snapshot_store
  end

  def call(conversation:, existing:, candidate:, metadata:)
    return build_outcome(:unmatched) if existing.nil? && candidate.nil?
    return handle_new_or_upgrade(conversation, existing, candidate, metadata) if create_or_upgrade?(existing, candidate)
    return handle_same_tier_enrichment(conversation, existing, candidate, metadata) if needs_same_tier_enrichment?(existing, candidate)

    handle_preserved(conversation, existing, metadata)
  end

  private

  def create_or_upgrade?(existing, candidate)
    return false if candidate.nil?

    existing.nil? || (existing.resolution_method != candidate.resolution_method && candidate.confidence > existing.confidence)
  end

  def handle_new_or_upgrade(conversation, existing, candidate, metadata)
    if @config[:dry_run]
      action = existing.present? ? :would_upgrade : :would_create
      return build_outcome(action, resolution_method: candidate.resolution_method, remote_candidate: remote_candidate?(candidate))
    end

    apply_create_or_upgrade(conversation, existing, candidate, metadata)
  end

  def apply_create_or_upgrade(conversation, existing, candidate, metadata)
    @snapshot_store&.record_before_mutation(conversation: conversation, existing: existing)
    enrichment = enrich_if_applicable(candidate, conversation)
    attrs = merge_attributes(candidate.attributes, enrichment.attributes, metadata)
    result = Psr::StructuredAttributionService.call(
      conversation: conversation, resolution_method: candidate.resolution_method,
      confidence: resolved_confidence(candidate, enrichment), attributes: attrs
    )
    build_outcome(
      map_service_status(result.status),
      resolution_method: result.attribution&.resolution_method || candidate.resolution_method,
      remote_status: enrichment.status, remote_candidate: remote_candidate?(candidate)
    )
  end

  def resolved_confidence(candidate, enrichment)
    return Psr::EnrichRefCodeJob::UNVERIFIED_CONFIDENCE if candidate.resolution_method == 'ref_code' && enrichment.status == :miss

    nil
  end

  def handle_same_tier_enrichment(conversation, existing, candidate, metadata)
    if @config[:dry_run]
      return build_outcome(
        :would_enrich,
        resolution_method: candidate.resolution_method, remote_candidate: true,
        metadata_eligible: missing_metadata_updates(existing, metadata).any?
      )
    end

    apply_same_tier_enrichment(conversation, existing, candidate, metadata)
  end

  def apply_same_tier_enrichment(conversation, existing, candidate, metadata)
    enrichment = @remote_enricher.enrich(candidate: candidate, conversation: conversation)
    return persist_same_tier_hit(conversation, existing, candidate, enrichment, metadata) if enrichment.status == :hit

    mark_remote_checked!(conversation, enrichment) if enrichment.status == :miss
    meta_updated = apply_missing_metadata!(conversation, existing, metadata)
    build_outcome(
      :preserved,
      resolution_method: existing.resolution_method, remote_status: enrichment.status,
      remote_candidate: true, metadata_eligible: meta_updated, metadata_updated: meta_updated
    )
  end

  def persist_same_tier_hit(conversation, existing, candidate, enrichment, metadata)
    @snapshot_store&.record_before_mutation(conversation: conversation, existing: existing)
    attrs = merge_same_tier_attributes(existing, enrichment.attributes, metadata)
    result = Psr::StructuredAttributionService.call(
      conversation: conversation, resolution_method: candidate.resolution_method,
      allow_same_tier_update: true, attributes: attrs
    )

    build_outcome(map_service_status(result.status), resolution_method: candidate.resolution_method, remote_status: :hit, remote_candidate: true)
  end

  def handle_preserved(conversation, existing, metadata)
    updates = missing_metadata_updates(existing, metadata)
    meta_updated = updates.any? && !@config[:dry_run] ? apply_missing_metadata!(conversation, existing, metadata) : false
    build_outcome(:preserved, resolution_method: existing.resolution_method, metadata_eligible: updates.any?, metadata_updated: meta_updated)
  end

  def needs_same_tier_enrichment?(existing, candidate)
    return false unless same_tier_remote_candidate?(existing, candidate)
    return true if force_re_enrich_ref_code?(existing, candidate)
    return false if remote_checked?(existing)

    missing_remote_fields?(existing, candidate)
  end

  def force_re_enrich_ref_code?(existing, candidate)
    @config[:force_re_enrich] && existing.resolution_method == 'ref_code' && existing.ref_code == candidate.attributes[:ref_code]
  end

  def same_tier_remote_candidate?(existing, candidate)
    return false unless @config[:enrich_remote] && existing.present? && candidate.present?

    existing.resolution_method == candidate.resolution_method && candidate.remote_payload.present?
  end

  def remote_checked?(existing)
    existing.evidence.is_a?(Hash) && existing.evidence['track_psr_checked'] == true
  end

  def missing_remote_fields?(existing, candidate)
    case existing.resolution_method
    when 'ref_code' then missing_ref_code_enrichment?(existing, candidate.attributes)
    when 'ad_payload' then missing_ad_enrichment?(existing, candidate.attributes)
    else false
    end
  end

  def missing_ref_code_enrichment?(existing, attrs)
    return false unless existing.ref_code == attrs[:ref_code]

    provisional_ref_code?(existing) || [existing.route_name, existing.utm_source, existing.clicked_at].all?(&:blank?)
  end

  def provisional_ref_code?(existing)
    existing.confidence < Psr::ConversationAttribution::CONFIDENCE_BY_METHOD['ref_code']
  end

  def missing_ad_enrichment?(existing, attrs)
    same_ad_identity?(existing, attrs) && [existing.utm_campaign, existing.utm_content, existing.passeio].all?(&:blank?)
  end

  def same_ad_identity?(existing, attrs)
    pairs = [[existing.ad_id, attrs[:ad_id]], [existing.ctwa_clid, attrs[:ctwa_clid]], [existing.ad_url, attrs[:ad_url]]]
    pairs.any? { |stored, incoming| stored.present? && incoming.present? && stored.to_s == incoming.to_s }
  end

  def enrich_if_applicable(candidate, conversation)
    return Psr::AttributionBackfill::RemoteEnricher::Outcome.new(status: :skipped, attributes: {}) unless remote_candidate?(candidate)

    @remote_enricher.enrich(candidate: candidate, conversation: conversation)
  end

  def remote_candidate?(candidate)
    @config[:enrich_remote] && candidate.remote_payload.present?
  end

  def merge_attributes(base_attrs, remote_attrs, metadata)
    merged = base_attrs.merge(remote_attrs.except(:evidence))
    merged[:evidence] = (base_attrs[:evidence] || {}).merge(remote_attrs[:evidence] || {})
    apply_metadata_defaults!(merged, metadata)
  end

  def merge_same_tier_attributes(existing, remote_attrs, metadata)
    merged = remote_attrs.dup
    merged[:message_at] = existing.message_at if existing.message_at.present?
    missing_metadata_updates(existing, metadata).each { |key, value| merged[key] ||= value }
    merged
  end

  def apply_metadata_defaults!(attrs, metadata)
    attrs[:passeio] ||= metadata.passeio if metadata.passeio.present?
    attrs[:travel_month] ||= metadata.travel_month if metadata.travel_month.present?
    attrs
  end

  def mark_remote_checked!(conversation, enrichment)
    conversation.with_lock do
      attribution = conversation.reload_psr_conversation_attribution
      next unless attribution

      @snapshot_store&.record_before_mutation(conversation: conversation, existing: attribution)
      extra_evidence = enrichment.attributes[:evidence] || { 'track_psr_checked' => true }
      updates = { evidence: (attribution.evidence || {}).merge(extra_evidence) }
      updates[:confidence] = Psr::EnrichRefCodeJob::UNVERIFIED_CONFIDENCE if provisional_ref_downgrade?(attribution)
      attribution.update!(updates)
    end
  end

  def provisional_ref_downgrade?(attribution)
    attribution.resolution_method == 'ref_code' && provisional_ref_code?(attribution)
  end

  def apply_missing_metadata!(conversation, existing, metadata)
    return false if missing_metadata_updates(existing, metadata).empty?

    updated = false
    conversation.with_lock do
      attribution = conversation.reload_psr_conversation_attribution
      updates = attribution ? missing_metadata_updates(attribution, metadata) : {}
      next if updates.empty?

      @snapshot_store&.record_before_mutation(conversation: conversation, existing: attribution)
      attribution.update!(updates)
      updated = true
    end
    updated
  end

  def missing_metadata_updates(attribution, metadata)
    updates = {}
    updates[:passeio] = metadata.passeio if metadata.passeio.present? && attribution.passeio.blank?
    updates[:travel_month] = metadata.travel_month if metadata.travel_month.present? && attribution.travel_month.blank?
    updates
  end

  def map_service_status(status)
    { attributed: :created, upgraded: :upgraded, updated: :updated, preserved: :preserved }.fetch(status, :preserved)
  end

  def build_outcome(action, **attrs)
    Outcome.new(**OUTCOME_DEFAULTS, action: action, **attrs)
  end
end
