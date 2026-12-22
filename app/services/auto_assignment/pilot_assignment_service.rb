class AutoAssignment::PilotAssignmentService < AutoAssignment::AssignmentService
  class << self
    def inbox_id
      configured = ENV.fetch('PSR_RANDOM_ASSIGNMENT_INBOX_ID', nil)
      return parse_inbox_id(configured) if configured.present?

      Conversations::AssignmentAccess.inbox_id
    end

    def enabled?(inbox)
      configured_id = inbox_id
      configured_id.present? && configured_id == (inbox.is_a?(Inbox) ? inbox.id : inbox)
    end

    def group_scope(account)
      Ryze::GroupConversations.scope(account, inbox_id: inbox_id)
    end

    def group?(conversation)
      Ryze::GroupConversations.group?(conversation, inbox_id: inbox_id)
    end

    def start_at
      configured = ENV.fetch('PSR_RANDOM_ASSIGNMENT_START_AT', nil)
      return unless configured&.match?(/(?:Z|[+-]\d{2}:\d{2})\z/)

      Time.iso8601(configured)
    rescue ArgumentError
      nil
    end

    def active?(inbox)
      return false unless enabled?(inbox) && inbox.enable_auto_assignment?

      cutoff = start_at
      cutoff.present? && cutoff <= Time.current
    end

    def wake_for_user(account_id:, user_id:)
      configured_inbox_id = inbox_id
      return unless configured_inbox_id && start_at

      inbox = Inbox.find_by(id: configured_inbox_id, account_id: account_id)
      return unless active?(inbox) && inbox.available_agents.exists?(user_id: user_id)

      AutoAssignment::AssignmentJob.enqueue_for_inbox(configured_inbox_id)
    end

    private

    def parse_inbox_id(raw)
      value = Integer(raw.to_s, 10, exception: false)
      value if value&.between?(1, (2**63) - 1)
    end
  end

  private

  def enabled?
    self.class.active?(inbox)
  end

  def uses_assignment_rate_limit?
    inbox.auto_assignment_v2_enabled?
  end

  def uses_legacy_capacity_limit?
    !inbox.auto_assignment_v2_enabled?
  end

  def expiring_queue?
    false
  end

  def find_available_agent(conversation)
    agents = eligible_agents(conversation)
    return Psr::NewLeadRoutingPolicy.preferred_agent(agents) if Psr::NewLeadRoutingPolicy.active?

    sample_agent(agents)
  end

  def sample_agent(agents)
    return nil if agents.blank?

    counts = open_counts_by_agent
    agents.min_by { |member| [counts.fetch(member.user_id, 0), member.user_id] }&.user
  end

  def open_counts_by_agent
    inbox.conversations.open
         .where(account_id: inbox.account_id)
         .where.not(assignee_id: nil)
         .group(:assignee_id)
         .count
  end

  def unassigned_conversations(limit)
    agent_ids = eligible_agents.map(&:user_id)
    return Conversation.none if agent_ids.empty?

    scope = apply_queue_exclusions(waiting_conversations)
    teams = inbox.account.teams.where(allow_auto_assign: true, id: TeamMember.where(user_id: agent_ids).select(:team_id))
    scoped = scope.where(team_id: teams.select(:id))
    scoped = scoped.or(scope.where(team_id: nil)) unless inbox.restrict_visibility_by_team?
    scoped.reorder(waiting_order, :id).limit(limit)
  end

  def waiting_conversations
    after_cutoff = Conversation.arel_table[:created_at].gteq(self.class.start_at)
    groups = self.class.group_scope(inbox.account).unassigned.open.where(after_cutoff)
    scope = inbox.conversations.unassigned.open
                 .where(account_id: inbox.account_id, ai_assignee_type: nil)
                 .where(after_cutoff)
                 .without_dormant_umbler_imports
                 .where.not(id: groups.select(:id))
    Psr::NewLeadRoutingPolicy.active? ? Psr::NewLeadRoutingPolicy.filter_new_leads(scope) : scope
  end

  def waiting_order
    conversations = Conversation.arel_table
    Arel::Nodes::NamedFunction.new('COALESCE', [conversations[:waiting_since], conversations[:created_at]]).asc
  end

  def claimable?(locked, conversation, agent)
    return false unless locked && locked.team_id == conversation.team_id
    return false unless locked.ai_assignee_type.nil? && assignable?(locked) && !self.class.group?(locked)

    inbox.inbox_members.exists?(user_id: agent.id)
  end

  def dispatch_assignment_event(_conversation, _agent)
    # The conversation's after_commit sends the assignment change and its provenance.
  end
end
