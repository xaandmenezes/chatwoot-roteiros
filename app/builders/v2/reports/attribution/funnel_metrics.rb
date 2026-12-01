class V2::Reports::Attribution::FunnelMetrics
  def initialize(account:)
    @account = account
  end

  def funnel_metadata(date_mode:)
    {
      date_mode: date_mode,
      configured: stages_for_role('converted').any? || stages_for_role('open_quote').any?,
      stages: active_stages.map { |stage| serialize_stage(stage) }
    }
  end

  def converted_scope_for_cohort(base_scope)
    role_scope_for_cohort('converted', base_scope: base_scope)
  end

  def open_quote_scope_for_cohort(base_scope)
    open_scope = role_scope_for_cohort('open_quote', base_scope: base_scope)
    converted_ids = converted_scope_for_cohort(base_scope).select(:id)
    open_scope.where.not(id: converted_ids)
  end

  def closed_at_transitions(role, base_scope:, range:)
    stages = stages_for_role(role)
    return Psr::ConversationStageTransition.none if stages.empty?

    Psr::ConversationStageTransition
      .active
      .where(account_id: account.id, entered_at: range, conversation_id: base_scope.select(:id))
      .where(valid_transitions_predicate(stages))
  end

  def closed_at_open_quote_transitions(base_scope:, range:)
    open_transitions = closed_at_transitions('open_quote', base_scope: base_scope, range: range)
    converted_ids = converted_scope_for_cohort(base_scope).select(:id)
    open_transitions.where.not(conversation_id: converted_ids)
  end

  def earliest_transitions(transitions, role:, range:)
    stages = stages_for_role(role)
    return Psr::ConversationStageTransition.none if stages.empty?

    earlier = Psr::ConversationStageTransition.arel_table.alias('earlier_psr_transitions')
    subquery = Arel::SelectManager.new(earlier).project(Arel.star).where(earlier_transition_match(earlier, stages, range))
    transitions.where(subquery.exists.not)
  end

  def counts_for_period(date_mode:, cohort_scope:, base_scope:, range:)
    if date_mode == 'closed_at'
      [
        closed_at_open_quote_transitions(base_scope: base_scope, range: range).distinct.count(:conversation_id),
        closed_at_transitions('converted', base_scope: base_scope, range: range).distinct.count(:conversation_id)
      ]
    else
      [
        open_quote_scope_for_cohort(cohort_scope).count,
        converted_scope_for_cohort(cohort_scope).count
      ]
    end
  end

  def conversion_rate(converted_count, total_leads)
    return 0.0 unless total_leads.positive?

    ((converted_count.to_f / total_leads) * 100).round(2)
  end

  def delta_percentage(current, previous)
    return 0.0 if current.to_f.zero? && previous.to_f.zero?
    return nil if previous.to_f.zero?

    (((current - previous).to_f / previous) * 100).round(1)
  end

  private

  attr_reader :account

  def active_stages
    @active_stages ||= account.psr_funnel_stages.active.ordered.to_a
  end

  def stages_for_role(role)
    active_stages.select { |stage| stage.role == role }
  end

  def role_scope_for_cohort(role, base_scope:)
    stages = stages_for_role(role)
    return Conversation.none if stages.empty?

    transition_ids = Psr::ConversationStageTransition
                     .active
                     .where(account_id: account.id)
                     .where(valid_transitions_predicate(stages))
                     .select(:conversation_id)

    label_titles = stages.flat_map(&:label_titles).compact_blank.uniq
    return base_scope.where(id: transition_ids) if label_titles.empty?

    tagged_ids = tagged_conversation_ids(label_titles)
    base_scope.where(id: transition_ids).or(base_scope.where(id: tagged_ids))
  end

  def valid_transitions_predicate(stages, table: Psr::ConversationStageTransition.arel_table)
    lower_trigger = Arel::Nodes::NamedFunction.new('LOWER', [table[:trigger_label]])

    stages.map do |stage|
      stage_match = table[:stage_id].eq(stage.id)
      non_label_match = table[:source].not_eq('label')
      label_match = if stage.label_titles.any?
                      table[:trigger_label].eq(nil).or(lower_trigger.in(stage.label_titles))
                    else
                      table[:trigger_label].eq(nil)
                    end
      stage_match.and(non_label_match.or(label_match))
    end.reduce(:or)
  end

  def tagged_conversation_ids(label_titles)
    tag_table = ActsAsTaggableOn::Tag.arel_table
    lower_name = Arel::Nodes::NamedFunction.new('LOWER', [tag_table[:name]])

    ActsAsTaggableOn::Tagging
      .joins(:tag)
      .where(taggable_type: 'Conversation', context: 'labels')
      .where(lower_name.in(label_titles))
      .select(:taggable_id)
  end

  def earlier_transition_match(earlier, stages, range)
    table = Psr::ConversationStageTransition.arel_table
    same_active = earlier[:account_id].eq(account.id)
                                      .and(earlier[:conversation_id].eq(table[:conversation_id]))
                                      .and(earlier[:exited_at].eq(nil))
                                      .and(earlier[:entered_at].between(range))
    same_active.and(valid_transitions_predicate(stages, table: earlier)).and(strictly_earlier_predicate(earlier, table))
  end

  def strictly_earlier_predicate(earlier, table)
    earlier[:entered_at].lt(table[:entered_at])
                        .or(earlier[:entered_at].eq(table[:entered_at]).and(earlier[:id].lt(table[:id])))
  end

  def serialize_stage(stage)
    {
      id: stage.id,
      name: stage.name,
      slug: stage.slug,
      role: stage.role,
      color: stage.color,
      label_titles: stage.label_titles
    }
  end
end
