class Psr::ConversationStageService
  def initialize(conversation, actor: Current.user)
    @conversation = conversation
    @actor = actor
  end

  def assign_stage!(stage_id:, source: 'manual', entered_at: Time.current, metadata: {})
    return nil unless @conversation&.persisted?

    now = entered_at || Time.current
    with_locked_conversation do |locked|
      result = apply_stage!(locked, stage_id, source, now, metadata)
      @conversation.reload if @conversation.object_id != locked.object_id
      result
    end
  end

  private

  def apply_stage!(locked, stage_id, source, now, metadata)
    return clear_stage!(locked, now) if stage_id.blank?

    stage = resolve_active_stage!(locked, stage_id)
    return stage if already_in_stage?(locked, stage)

    close_other_active_transitions!(locked, stage.id, now)
    open_transition_if_needed!(locked, stage, source, now, metadata)
    locked.update!(psr_funnel_stage_id: stage.id) if locked.psr_funnel_stage_id != stage.id
    stage
  end

  def with_locked_conversation
    if @conversation.changed?
      Conversation.transaction { yield Conversation.lock.find(@conversation.id) }
    else
      @conversation.with_lock { yield @conversation }
    end
  end

  def clear_stage!(locked, now)
    locked.psr_stage_transitions.active.find_each do |transition|
      transition.update!(exited_at: now)
    end
    locked.update!(psr_funnel_stage_id: nil) if locked.psr_funnel_stage_id.present?
    nil
  end

  def resolve_active_stage!(locked, stage_id)
    stage = locked.account.psr_funnel_stages.find(stage_id)
    return stage if stage.active?

    stage.errors.add(:active, 'must be active')
    raise ActiveRecord::RecordInvalid, stage
  end

  def already_in_stage?(locked, stage)
    locked.psr_funnel_stage_id == stage.id &&
      locked.psr_stage_transitions.active.exists?(stage_id: stage.id)
  end

  def close_other_active_transitions!(locked, stage_id, now)
    locked.psr_stage_transitions.active.where.not(stage_id: stage_id).find_each do |transition|
      transition.update!(exited_at: now)
    end
  end

  def open_transition_if_needed!(locked, stage, source, now, metadata)
    return if locked.psr_stage_transitions.active.exists?(stage_id: stage.id)

    locked.psr_stage_transitions.create!(
      account_id: locked.account_id,
      stage: stage,
      source: source.to_s,
      entered_at: now,
      metadata: build_metadata(metadata)
    )
  end

  def build_metadata(metadata)
    base = metadata.is_a?(Hash) ? metadata.deep_stringify_keys : {}
    actor_info = { 'actor_id' => @actor&.id, 'actor_name' => @actor&.name }.compact
    shift_info = Viari::ShiftService.current_shift_metadata(account: @conversation.account, user: @actor)
    base.merge(actor_info).merge(shift_info)
  end
end
