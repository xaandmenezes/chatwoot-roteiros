class Psr::StageTransitionRecorder
  def self.sync_labels(conversation:, current_labels:, occurred_at: Time.current)
    new(conversation).sync_labels(current_labels: current_labels, occurred_at: occurred_at)
  end

  def self.record_external(conversation:, stage:, source: 'viari', entered_at: Time.current, metadata: {})
    new(conversation).record_external(stage: stage, source: source, entered_at: entered_at, metadata: metadata)
  end

  def initialize(conversation)
    @conversation = conversation
  end

  def sync_labels(current_labels:, occurred_at: Time.current)
    return unless @conversation&.persisted?

    normalized_labels = normalize_labels(current_labels)
    with_locked_conversation do |locked|
      apply_label_sync(locked, normalized_labels, occurred_at || Time.current)
    end
  end

  def record_external(stage:, source: 'viari', entered_at: Time.current, metadata: {})
    return nil unless @conversation&.persisted? && stage.present?

    with_locked_conversation do |locked|
      transition = find_or_create_external_transition(locked, stage, source, entered_at, metadata)
      locked.update!(psr_funnel_stage_id: stage.id) if locked.psr_funnel_stage_id.blank?
      transition
    end
  end

  private

  def find_or_create_external_transition(locked, stage, source, entered_at, metadata)
    locked.psr_stage_transitions.active.find_by(stage_id: stage.id) ||
      locked.psr_stage_transitions.create!(
        account_id: locked.account_id,
        stage: stage,
        source: source.to_s,
        entered_at: entered_at || Time.current,
        metadata: metadata.is_a?(Hash) ? metadata.deep_stringify_keys : {}
      )
  end

  def with_locked_conversation
    if @conversation.changed?
      Conversation.transaction { yield Conversation.lock.find(@conversation.id) }
    else
      @conversation.with_lock { yield @conversation }
    end
  end

  def normalize_labels(labels)
    Array(labels).map { |label| label.to_s.strip.downcase }.compact_blank.uniq
  end

  def apply_label_sync(locked, normalized_labels, occurred_at)
    stages = locked.account.psr_funnel_stages.active.ordered.to_a
    active_transitions = locked.psr_stage_transitions.active.to_a
    matched_stages = stages.select { |stage| stage.label_titles.intersect?(normalized_labels) }

    open_matched_stages(locked, matched_stages, active_transitions, normalized_labels, occurred_at)
    close_removed_stages(active_transitions, matched_stages, occurred_at)
  end

  def open_matched_stages(locked, matched_stages, active_transitions, normalized_labels, occurred_at)
    active_stage_ids = active_transitions.to_set(&:stage_id)

    matched_stages.each do |stage|
      next if active_stage_ids.include?(stage.id)

      trigger_label = (stage.label_titles & normalized_labels).first
      locked.psr_stage_transitions.create!(
        account_id: locked.account_id,
        stage: stage,
        source: 'label',
        trigger_label: trigger_label,
        entered_at: occurred_at,
        metadata: build_transition_metadata(locked)
      )
      locked.update!(psr_funnel_stage_id: stage.id) if locked.psr_funnel_stage_id.blank?
    end
  end

  def build_transition_metadata(locked)
    actor_info = { 'actor_id' => Current.user&.id, 'actor_name' => Current.user&.name }.compact
    shift_info = Viari::ShiftService.current_shift_metadata(account: locked.account, user: Current.user)
    actor_info.merge(shift_info)
  end

  def close_removed_stages(active_transitions, matched_stages, occurred_at)
    matched_stage_ids = matched_stages.to_set(&:id)

    active_transitions.each do |transition|
      next unless transition.source == 'label'
      next if matched_stage_ids.include?(transition.stage_id)

      transition.update!(exited_at: occurred_at)
    end
  end
end
