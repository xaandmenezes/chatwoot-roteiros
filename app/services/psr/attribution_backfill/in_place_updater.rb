class Psr::AttributionBackfill::InPlaceUpdater
  def initialize(snapshot_store: nil)
    @snapshot_store = snapshot_store
  end

  def mark_remote_checked!(conversation:, enrichment:)
    update_under_lock(conversation) { |attribution| remote_miss_updates(attribution, enrichment) }
  end

  def apply_missing_metadata!(conversation:, existing:, metadata:)
    return false if missing_metadata_updates(existing, metadata).empty?

    update_under_lock(conversation) { |attribution| missing_metadata_updates(attribution, metadata) }
  end

  def missing_metadata_updates(attribution, metadata)
    updates = {}
    updates[:passeio] = metadata.passeio if metadata.passeio.present? && attribution.passeio.blank?
    updates[:travel_month] = metadata.travel_month if metadata.travel_month.present? && attribution.travel_month.blank?
    updates
  end

  private

  def update_under_lock(conversation)
    updated = false
    conversation.with_lock do
      attribution = conversation.reload_psr_conversation_attribution
      next unless attribution

      updates = yield(attribution)
      next if updates.empty?

      previous = attribution.attributes.deep_dup
      attribution.update!(updates)
      @snapshot_store&.record_before_mutation(conversation: conversation, existing: previous)
      updated = true
    end
    updated
  end

  def remote_miss_updates(attribution, enrichment)
    evidence = attribution.evidence.is_a?(Hash) ? attribution.evidence : {}
    merged_evidence = evidence.merge(remote_miss_evidence(attribution, evidence, enrichment))
    updates = {}
    updates[:evidence] = merged_evidence if merged_evidence != evidence
    updates[:confidence] = Psr::EnrichRefCodeJob::UNVERIFIED_CONFIDENCE if downgrade_unverified_ref?(attribution, evidence)
    updates
  end

  def remote_miss_evidence(attribution, evidence, enrichment)
    extra = (enrichment.attributes[:evidence] || { 'track_psr_checked' => true }).dup
    return extra unless attribution.resolution_method == 'ref_code'

    if evidence['ref_code_verified'] == true
      extra.delete('ref_code_verified')
    else
      extra['ref_code_verified'] = false
    end
    extra
  end

  def downgrade_unverified_ref?(attribution, evidence)
    return false unless attribution.resolution_method == 'ref_code'
    return false if evidence['ref_code_verified'] == true

    attribution.confidence > Psr::EnrichRefCodeJob::UNVERIFIED_CONFIDENCE
  end
end
