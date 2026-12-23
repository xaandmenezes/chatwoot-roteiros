class AutoAssignment::MorningBatchAssignmentService
  DEFAULT_BATCH_LIMIT = 500
  ASSIGNED_AT_KEY = 'psr_sla_assigned_at'.freeze

  pattr_initialize [:inbox!]

  def perform(limit: DEFAULT_BATCH_LIMIT, now: Time.current)
    return 0 unless enabled?

    conversations = waiting_conversations(limit, now).to_a
    return 0 if conversations.empty?

    counts_by_agent = open_counts_by_agent
    conversations.count { |conversation| assign_if_eligible(conversation, counts_by_agent, now) }
  end

  private

  def enabled?
    inbox.present? && inbox.enable_auto_assignment?
  end

  def assign_if_eligible(conversation, counts_by_agent, now)
    return false unless active_customer_conversation?(conversation, now)

    agent = next_equitable_agent(conversation, counts_by_agent)
    return false unless agent && claim_and_assign(conversation, agent, now)

    counts_by_agent[agent.id] = counts_by_agent.fetch(agent.id, 0) + 1
    true
  end

  def waiting_conversations(limit, now)
    scope = inbox.conversations.unassigned.open
                 .where(account_id: inbox.account_id, ai_assignee_type: nil)
                 .without_dormant_umbler_imports
    scope = exclude_pilot_groups(scope)
    scope = Psr::NewLeadRoutingPolicy.exclude_outbound_only(scope)
    scope = filter_assignable_teams(scope)
    scope = apply_age_exclusions(scope, now)
    order_conversations(scope).limit(limit)
  end

  def exclude_pilot_groups(scope)
    groups = Ryze::GroupConversations.scope(inbox.account, inbox_id: inbox.id)
    scope.where.not(id: groups.select(:id))
  end

  def filter_assignable_teams(scope)
    auto_team_ids = inbox.account.teams.where(allow_auto_assign: true).select(:id)
    scoped = scope.where(team_id: auto_team_ids)
    inbox.restrict_visibility_by_team? ? scoped : scoped.or(scope.where(team_id: nil))
  end

  def apply_age_exclusions(scope, now)
    hours = age_exclusion_hours
    return scope unless hours.positive?

    scope.where('conversations.last_activity_at >= ?', now - hours.hours)
  end

  def age_exclusion_hours
    policy = inbox.assignment_policy
    return policy.exclude_older_than_hours.to_i if policy&.exclude_older_than_hours.present?

    AssignmentPolicy::DEFAULT_EXCLUDE_OLDER_THAN_HOURS
  end

  def order_conversations(scope)
    Psr::NewLeadRoutingPolicy.prioritize_new_leads(scope.reorder(nil), account_id: inbox.account_id)
                             .order(created_at: :asc, id: :asc)
  end

  def active_customer_conversation?(conversation, now)
    return true if Psr::NewLeadRoutingPolicy.new_lead?(conversation)

    latest = latest_public_message(conversation)
    return false unless latest&.incoming?

    hours = age_exclusion_hours
    !hours.positive? || latest.created_at >= now - hours.hours
  end

  def latest_public_message(conversation)
    conversation.messages.reorder(created_at: :desc, id: :desc)
                .where(private: false, message_type: Psr::NewLeadRoutingPolicy::REAL_MESSAGE_TYPES)
                .first
  end

  def next_equitable_agent(conversation, counts_by_agent)
    candidates = eligible_agents_for(conversation)
    return nil if candidates.empty?
    return round_robin_selector.select_agent(candidates) if use_round_robin_for_new_leads?

    candidates.min_by { |member| [counts_by_agent.fetch(member.user_id, 0), member.user_id] }&.user
  end

  def use_round_robin_for_new_leads?
    Psr::NewLeadRoutingPolicy.restricted_user_ids_for(inbox.account_id).any?
  end

  def round_robin_selector
    @round_robin_selector ||= AutoAssignment::RoundRobinSelector.new(inbox: inbox)
  end

  def eligible_agents_for(conversation)
    members = inbox.inbox_members
                   .joins(user: :account_users)
                   .where(account_users: { account_id: inbox.account_id, accepts_conversations: true })
                   .includes(:user)

    team = resolve_target_team(conversation)
    candidates = if team.blank?
                   members.to_a
                 elsif team.allow_auto_assign?
                   members.where(user_id: team.members.select(:id)).to_a
                 else
                   []
                 end

    Psr::NewLeadRoutingPolicy.eligible_agents_for_conversation(candidates, conversation, account_id: inbox.account_id)
  end

  def resolve_target_team(conversation)
    return conversation.team if conversation.team_id.present?

    Psr::CommercialSetupService.aligned_teams(inbox.account)[:sales]
  end

  def open_counts_by_agent
    inbox.conversations.open
         .where(account_id: inbox.account_id)
         .where.not(assignee_id: nil)
         .group(:assignee_id)
         .count
  end

  def claim_and_assign(conversation, agent, now)
    Current.executed_by = inbox.assignment_policy || inbox

    Conversation.transaction do
      locked = inbox.conversations.where(id: conversation.id).unassigned.open.lock('FOR UPDATE SKIP LOCKED').first
      next false unless locked && locked.ai_assignee_type.nil?

      attrs = (locked.additional_attributes || {}).merge(
        ASSIGNED_AT_KEY => now.iso8601,
        'psr_sla_assignment_source' => 'morning_batch'
      )
      locked.update!(assignee: agent, additional_attributes: attrs)
      true
    end
  ensure
    Current.executed_by = nil
  end
end
