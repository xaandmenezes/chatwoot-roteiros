class Psr::LeadReassignmentSlaService
  DEFAULT_SLA_HOURS = 3
  ASSIGNED_AT_KEY = 'psr_sla_assigned_at'.freeze
  REASSIGNMENT_COUNT_KEY = 'psr_sla_reassignment_count'.freeze
  LAST_REASON_KEY = 'psr_sla_last_reason'.freeze

  def initialize(inbox:, now: Time.current, sla_hours: nil)
    @inbox = inbox
    @now = now
    @sla_hours = sla_hours || self.class.sla_hours
  end

  class << self
    def enabled?
      ENV.fetch('PSR_SALES_SLA_ENABLED', 'true').to_s.downcase != 'false'
    end

    def sla_hours
      configured = Integer(ENV.fetch('PSR_SALES_SLA_HOURS', nil).to_s, 10, exception: false)
      configured&.positive? ? configured : DEFAULT_SLA_HOURS
    end

    def inactivity_reassignment_seconds
      Psr::AgentInactivityPolicy.threshold_seconds
    end
  end

  def perform(limit: 200)
    return 0 unless eligible_run?

    online_members = @inbox.available_agents.to_a
    return 0 if online_members.empty?

    process_candidates(limit, online_members)
  end

  private

  def eligible_run?
    self.class.enabled? && @inbox.present? && @inbox.enable_auto_assignment? && Psr::BusinessHours.in_window?(@now)
  end

  def process_candidates(limit, online_members)
    online_ids = online_members.to_set(&:user_id)
    counts_by_agent = open_counts_by_agent
    reassigned = 0

    candidate_conversations(limit).each do |conversation|
      reason = reassignment_reason(conversation, online_ids)
      next unless reason

      replacement = select_replacement(conversation, online_members, counts_by_agent)
      next unless replacement && reassign_conversation(conversation, replacement, reason)

      adjust_counts(counts_by_agent, conversation.assignee_id, replacement.id)
      reassigned += 1
    end

    reassigned
  end

  def adjust_counts(counts_by_agent, previous_id, new_id)
    counts_by_agent[previous_id] = [counts_by_agent.fetch(previous_id, 1) - 1, 0].max
    counts_by_agent[new_id] = counts_by_agent.fetch(new_id, 0) + 1
  end

  def candidate_conversations(limit)
    groups = Ryze::GroupConversations.scope(@inbox.account, inbox_id: @inbox.id)
    auto_team_ids = @inbox.account.teams.where(allow_auto_assign: true).select(:id)
    base = @inbox.conversations.open
                 .where(account_id: @inbox.account_id, ai_assignee_type: nil)
                 .where.not(assignee_id: nil)
                 .without_dormant_umbler_imports
                 .where.not(id: groups.select(:id))

    base.where(team_id: auto_team_ids)
        .or(base.where(team_id: nil))
        .includes(:team, :assignee)
        .reorder(created_at: :asc, id: :asc)
        .limit(limit)
        .to_a
  end

  def reassignment_reason(conversation, online_ids)
    reference_time = assignment_reference_time(conversation)
    return nil if agent_replied_since?(conversation, reference_time)
    return 'sla_3h_no_reply' if Psr::BusinessHours.sla_breached?(since: reference_time, threshold_hours: @sla_hours, now: @now)
    return 'assignee_inactive' if assignee_inactive?(conversation, online_ids, reference_time)

    nil
  end

  def assignee_inactive?(conversation, online_ids, reference_time)
    return false if online_ids.include?(conversation.assignee_id)

    Psr::BusinessHours.elapsed_seconds(reference_time, @now) >= self.class.inactivity_reassignment_seconds
  end

  def assignment_reference_time(conversation)
    raw = conversation.additional_attributes&.dig(ASSIGNED_AT_KEY)
    parsed = Time.iso8601(raw) if raw.present?
    parsed || conversation.created_at
  rescue ArgumentError
    conversation.created_at
  end

  def agent_replied_since?(conversation, reference_time)
    return true if conversation.first_reply_created_at.present? && conversation.first_reply_created_at >= reference_time

    conversation.messages.outgoing
                .where(private: false, sender_type: 'User', sender_id: conversation.assignee_id)
                .exists?(created_at: reference_time..)
  end

  def select_replacement(conversation, online_members, counts_by_agent)
    eligible = eligible_replacements(conversation, online_members)
    return nil if eligible.empty?

    eligible.min_by { |member| [counts_by_agent.fetch(member.user_id, 0), member.user_id] }&.user
  end

  def eligible_replacements(conversation, online_members)
    candidates = online_members.reject { |member| member.user_id == conversation.assignee_id }
    candidates = Psr::NewLeadRoutingPolicy.exclude_only_new_leads_agents(candidates, account_id: @inbox.account_id)
    team = conversation.team || Psr::CommercialSetupService.aligned_teams(@inbox.account)[:sales]
    return candidates if team.blank?

    team_user_ids = team.members.ids.to_set
    candidates.select { |member| team_user_ids.include?(member.user_id) }
  end

  def open_counts_by_agent
    @inbox.conversations.open.where(account_id: @inbox.account_id).where.not(assignee_id: nil).group(:assignee_id).count
  end

  def reassign_conversation(conversation, replacement, reason)
    previous_assignee = conversation.assignee
    return false unless persist_reassignment(conversation, replacement, reason)

    record_activity_message(conversation, previous_assignee, replacement, reason)
    true
  end

  def persist_reassignment(conversation, replacement, reason)
    Conversation.transaction do
      locked = @inbox.conversations.where(id: conversation.id, assignee_id: conversation.assignee_id).open.lock('FOR UPDATE SKIP LOCKED').first
      next false unless locked
      next false if agent_replied_since?(locked, assignment_reference_time(locked))

      attrs = (locked.additional_attributes || {}).merge(
        ASSIGNED_AT_KEY => @now.iso8601,
        REASSIGNMENT_COUNT_KEY => locked.additional_attributes&.dig(REASSIGNMENT_COUNT_KEY).to_i + 1,
        LAST_REASON_KEY => reason
      )
      locked.update!(assignee: replacement, additional_attributes: attrs)
      true
    end
  end

  def record_activity_message(conversation, previous_assignee, replacement, reason)
    key = reason == 'assignee_inactive' ? 'conversations.activity.sla.reassigned_inactive' : 'conversations.activity.sla.reassigned_no_reply'
    content = I18n.with_locale(conversation.account.locale || I18n.default_locale) do
      I18n.t(key, previous_assignee: previous_assignee&.name || '-', new_assignee: replacement.name, hours: @sla_hours)
    end

    Conversations::ActivityMessageJob.perform_later(
      conversation,
      { account_id: conversation.account_id, inbox_id: conversation.inbox_id, message_type: :activity, content: content }
    )
  end
end
