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
    @in_place_updater = Psr::AttributionBackfill::InPlaceUpdater.new(snapshot_store: snapshot_store)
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

    apply_create_or_upgrade(conversation, candidate, metadata)
  end

  def apply_create_or_upgrade(conversation, candidate, metadata)
    enrichment = enrich_if_applicable(candidate, conversation)
    attrs = merge_attributes(candidate.attributes, enrichment.attributes, metadata)
    result = Psr::StructuredAttributionService.call(
      conversation: conversation, resolution_method: candidate.resolution_method,
      confidence: resolved_confidence(candidate, enrichment), attributes: attrs,
      on_mutated: snapshot_callback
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
        metadata_eligible: @in_place_updater.missing_metadata_updates(existing, metadata).any?
      )
    end

    apply_same_tier_enrichment(conversation, existing, candidate, metadata)
  end

  def apply_same_tier_enrichment(conversation, existing, candidate, metadata)
    enrichment = @remote_enricher.enrich(candidate: candidate, conversation: conversation)
    return persist_same_tier_hit(conversation, existing, candidate, enrichment, metadata) if enrichment.status == :hit

    @in_place_updater.mark_remote_checked!(conversation: conversation, enrichment: enrichment) if enrichment.status == :miss
    meta_updated = @in_place_updater.apply_missing_metadata!(conversation: conversation, existing: existing, metadata: metadata)
    build_outcome(
      :preserved,
      resolution_method: existing.resolution_method, remote_status: enrichment.status,
      remote_candidate: true, metadata_eligible: meta_updated, metadata_updated: meta_updated
    )
  end

  def persist_same_tier_hit(conversation, existing, candidate, enrichment, metadata)
    attrs = merge_same_tier_attributes(existing, enrichment.attributes, metadata)
    result = Psr::StructuredAttributionService.call(
      conversation: conversation, resolution_method: candidate.resolution_method,
      allow_same_tier_update: true, attributes: attrs, on_mutated: snapshot_callback
    )

    build_outcome(map_service_status(result.status), resolution_method: candidate.resolution_method, remote_status: :hit, remote_candidate: true)
  end

  def handle_preserved(conversation, existing, metadata)
    updates = @in_place_updater.missing_metadata_updates(existing, metadata)
    meta_updated = updates.any? && !@config[:dry_run] &&
                   @in_place_updater.apply_missing_metadata!(conversation: conversation, existing: existing, metadata: metadata)
    build_outcome(:preserved, resolution_method: existing.resolution_method, metadata_eligible: updates.any?, metadata_updated: meta_updated)
  end

  def snapshot_callback
    return nil unless @snapshot_store&.enabled?

    lambda do |conversation:, previous_attributes:|
      @snapshot_store.record_before_mutation(conversation: conversation, existing: previous_attributes)
    end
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
    @in_place_updater.missing_metadata_updates(existing, metadata).each { |key, value| merged[key] ||= value }
    merged
  end

  def apply_metadata_defaults!(attrs, metadata)
    attrs[:passeio] ||= metadata.passeio if metadata.passeio.present?
    attrs[:travel_month] ||= metadata.travel_month if metadata.travel_month.present?
    attrs
  end

  def map_service_status(status)
    { attributed: :created, upgraded: :upgraded, updated: :updated, preserved: :preserved }.fetch(status, :preserved)
  end

  def build_outcome(action, **attrs)
    Outcome.new(**OUTCOME_DEFAULTS, action: action, **attrs)
  end
end
