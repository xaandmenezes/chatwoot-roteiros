class Psr::AttributionBackfill::StageTransitionBackfiller
  Outcome = Data.define(:eligible, :created)

  def initialize(account:, dry_run:)
    @account = account
    @dry_run = dry_run
    @stages = account.psr_funnel_stages.active.ordered.to_a
  end

  def call(conversation:, labels:, active_stage_ids:)
    return Outcome.new(eligible: 0, created: 0) if @stages.empty?

    normalized = normalize_labels(labels)
    return Outcome.new(eligible: 0, created: 0) if normalized.empty?

    missing = missing_stages(normalized, active_stage_ids)
    return Outcome.new(eligible: 0, created: 0) if missing.empty?
    return Outcome.new(eligible: missing.size, created: 0) if @dry_run

    created = create_missing_transitions!(conversation, missing, normalized)
    Outcome.new(eligible: missing.size, created: created)
  end

  private

  def normalize_labels(labels)
    Array(labels).map { |label| label.to_s.strip.downcase }.compact_blank.uniq
  end

  def missing_stages(normalized_labels, active_stage_ids)
    existing_ids = active_stage_ids || Set.new
    @stages.select { |stage| !existing_ids.include?(stage.id) && stage.label_titles.intersect?(normalized_labels) }
  end

  def create_missing_transitions!(conversation, missing, normalized_labels)
    entered_at = historical_timestamp(conversation)
    created = 0

    conversation.with_lock do
      current_active_ids = conversation.psr_stage_transitions.active.pluck(:stage_id).to_set
      missing.each do |stage|
        next if current_active_ids.include?(stage.id)

        create_transition!(conversation, stage, normalized_labels, entered_at)
        created += 1
      end
    end
    created
  end

  def create_transition!(conversation, stage, normalized_labels, entered_at)
    trigger_label = (stage.label_titles & normalized_labels).first
    conversation.psr_stage_transitions.create!(
      account_id: conversation.account_id,
      stage: stage,
      source: 'label',
      trigger_label: trigger_label,
      entered_at: entered_at,
      metadata: { 'backfill' => true }
    )
    assign_funnel_stage!(conversation, stage)
  end

  def assign_funnel_stage!(conversation, stage)
    return if conversation.psr_funnel_stage_id.present?

    # Preserve historical updated_at and avoid firing live Conversation callbacks during backfill.
    conversation.update_columns(psr_funnel_stage_id: stage.id) # rubocop:disable Rails/SkipsModelValidations
  end

  def historical_timestamp(conversation)
    conversation.last_activity_at || conversation.updated_at || conversation.created_at
  end
end
