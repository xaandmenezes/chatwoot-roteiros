class Psr::ConversationStageService
  def initialize(conversation, actor: Current.user)
    @conversation = conversation
    @actor = actor
  end

  def assign_stage!(stage_id:, source: 'manual', entered_at: Time.current, metadata: {})
    return nil unless @conversation&.persisted?

    now = entered_at || Time.current

    @conversation.with_lock do
      return clear_stage!(now) if stage_id.blank?

      stage = resolve_active_stage!(stage_id)
      return stage if already_in_stage?(stage)

      close_other_active_transitions!(stage.id, now)
      open_transition_if_needed!(stage, source, now, metadata)
      @conversation.update!(psr_funnel_stage_id: stage.id) if @conversation.psr_funnel_stage_id != stage.id
      stage
    end
  end

  private

  def clear_stage!(now)
    @conversation.psr_stage_transitions.active.find_each do |transition|
      transition.update!(exited_at: now)
    end
    @conversation.update!(psr_funnel_stage_id: nil) if @conversation.psr_funnel_stage_id.present?
    nil
  end

  def resolve_active_stage!(stage_id)
    stage = @conversation.account.psr_funnel_stages.find(stage_id)
    return stage if stage.active?

    stage.errors.add(:active, 'must be active')
    raise ActiveRecord::RecordInvalid, stage
  end

  def already_in_stage?(stage)
    @conversation.psr_funnel_stage_id == stage.id &&
      @conversation.psr_stage_transitions.active.exists?(stage_id: stage.id)
  end

  def close_other_active_transitions!(stage_id, now)
    @conversation.psr_stage_transitions.active.where.not(stage_id: stage_id).find_each do |transition|
      transition.update!(exited_at: now)
    end
  end

  def open_transition_if_needed!(stage, source, now, metadata)
    return if @conversation.psr_stage_transitions.active.exists?(stage_id: stage.id)

    @conversation.psr_stage_transitions.create!(
      account_id: @conversation.account_id,
      stage: stage,
      source: source.to_s,
      entered_at: now,
      metadata: build_metadata(metadata)
    )
  end

  def build_metadata(metadata)
    base = metadata.is_a?(Hash) ? metadata.deep_stringify_keys : {}
    actor_info = { 'actor_id' => @actor&.id, 'actor_name' => @actor&.name }.compact
    base.merge(actor_info)
  end
end
