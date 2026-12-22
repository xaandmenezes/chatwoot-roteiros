class Psr::AssignmentResetService
  DEFAULT_TEAM_NAME = 'atendimento'.freeze
  BATCH_SIZE = 500

  # rubocop:disable Metrics/ParameterLists
  def initialize(
    account_id:,
    inbox_id: nil,
    only_new_leads_email: nil,
    max_age_days: Psr::NewLeadRoutingPolicy.max_age_days,
    max_outgoing_messages: Psr::NewLeadRoutingPolicy.max_outgoing_messages,
    default_team_name: DEFAULT_TEAM_NAME,
    update_policy: true,
    apply: false
  )
    @account = Account.find(account_id)
    @inbox_id = inbox_id
    @only_new_leads_agent = resolve_agent_by_email(only_new_leads_email)
    @max_age_days = max_age_days.to_i
    @max_outgoing_messages = max_outgoing_messages.to_i
    @default_team = resolve_default_team(default_team_name)
    @update_policy = update_policy
    @apply = apply
    @rr_index = 0
  end
  # rubocop:enable Metrics/ParameterLists

  def perform
    summary = initial_summary
    recalculate_last_activity_at! if @apply
    update_settings! if @apply

    process_open_conversations(summary)
    summary
  end

  private

  def initial_summary
    {
      account_id: @account.id, inbox_id: @inbox_id,
      only_new_leads_agent_id: @only_new_leads_agent&.id,
      default_team_id: @default_team&.id,
      new_lead_agent_ids: new_lead_pool_agent_ids,
      max_age_days: @max_age_days, max_outgoing_messages: @max_outgoing_messages,
      apply: @apply, open_conversations: base_scope.count,
      kept_with_responder: 0, restored_to_last_responder: 0,
      distributed_new_leads: 0, unassigned_legacy: 0, already_unassigned_legacy: 0
    }
  end

  def resolve_agent_by_email(email)
    return nil if email.blank?

    @account.users.find_by('LOWER(email) = ?', email.to_s.strip.downcase)
  end

  def resolve_default_team(name)
    return nil if name.blank?

    @account.teams.find_by('LOWER(name) = ?', name.to_s.strip.downcase)
  end

  def base_scope
    scope = @account.conversations.open
    scope = scope.where(inbox_id: @inbox_id) if @inbox_id.present?
    groups = Ryze::GroupConversations.scope(@account, inbox_id: @inbox_id)
    scope.where.not(id: groups.select(:id))
  end

  def agent_user_ids
    @agent_user_ids ||= @account.account_users.where(role: :agent).pluck(:user_id).to_set
  end

  def new_lead_pool_agent_ids
    @new_lead_pool_agent_ids ||= begin
      scope = @account.account_users.where(accepts_conversations: true)
      scope = scope.where(user_id: @default_team.members.select(:id)) if @default_team.present?
      scope.order(:user_id).pluck(:user_id)
    end
  end

  def recalculate_last_activity_at!
    inbox_clause = @inbox_id.present? ? " AND c.inbox_id = #{Integer(@inbox_id, 10)}" : ''
    sql = <<~SQL.squish
      UPDATE conversations c
      SET last_activity_at = COALESCE(
        (
          SELECT MAX(m.created_at)
          FROM messages m
          WHERE m.conversation_id = c.id
            AND m.message_type IN (#{Psr::NewLeadRoutingPolicy::REAL_MESSAGE_TYPES.join(', ')})
            AND m.private = FALSE
        ),
        c.created_at
      )
      WHERE c.account_id = #{@account.id}
        AND c.status = #{Conversation.statuses[:open]}#{inbox_clause}
    SQL
    ActiveRecord::Base.connection.execute(sql)
  end

  # rubocop:disable Rails/SkipsModelValidations
  def update_settings!
    if @only_new_leads_agent.present?
      @account.account_users.where(user_id: @only_new_leads_agent.id).update_all(only_new_leads: true, updated_at: Time.current)
    end

    if @default_team.present?
      inboxes = @inbox_id.present? ? @account.inboxes.where(id: @inbox_id) : @account.inboxes.where(enable_auto_assignment: true)
      inboxes.where(default_team_id: nil).update_all(default_team_id: @default_team.id, updated_at: Time.current)
    end

    return unless @update_policy && @max_age_days.positive?

    @account.assignment_policies.update_all(exclude_older_than_hours: @max_age_days * 24, updated_at: Time.current)
  end
  # rubocop:enable Rails/SkipsModelValidations

  def process_open_conversations(summary)
    cutoff = @max_age_days.days.ago

    base_scope.in_batches(of: BATCH_SIZE) do |batch|
      rows = batch.pluck(:id, :assignee_id, :team_id, :created_at)
      ids = rows.map(&:first)
      responders = last_human_responders(ids)
      dir_counts = message_direction_counts(ids)

      apply_batch_decisions(rows, responders, dir_counts, cutoff, summary)
    end
  end

  def last_human_responders(conversation_ids)
    return {} if agent_user_ids.empty?

    Message.where(
      conversation_id: conversation_ids,
      message_type: Message.message_types[:outgoing],
      private: false,
      sender_type: 'User',
      sender_id: agent_user_ids.to_a
    ).reorder(created_at: :desc, id: :desc)
           .pluck(:conversation_id, :sender_id)
           .each_with_object({}) do |(conv_id, sender_id), map|
             map[conv_id] ||= sender_id
           end
  end

  def message_direction_counts(conversation_ids)
    Message.where(
      conversation_id: conversation_ids,
      message_type: Psr::NewLeadRoutingPolicy::REAL_MESSAGE_TYPES,
      private: false
    ).reorder(nil).group(:conversation_id, :message_type).count
  end

  def apply_batch_decisions(rows, responders, dir_counts, cutoff, summary)
    buckets = { assign: Hash.new { |h, k| h[k] = [] }, team: [], unassign: [] }
    rows.each { |row| classify_row(row, responders, dir_counts, cutoff, buckets, summary) }
    persist_batch_updates(buckets) if @apply
  end

  # rubocop:disable Metrics/ParameterLists
  def classify_row(row, responders, dir_counts, cutoff, buckets, summary)
    conv_id, assignee_id, team_id, created_at = row
    responder_id = responders[conv_id]
    if responder_id.present?
      classify_answered(conv_id, assignee_id, responder_id, buckets[:assign], summary)
    elsif new_lead_row?(conv_id, created_at, dir_counts, cutoff) && new_lead_pool_agent_ids.any?
      assign_new_lead(conv_id, assignee_id, team_id, buckets, summary)
    else
      classify_unanswered_legacy(conv_id, assignee_id, buckets[:unassign], summary)
    end
  end
  # rubocop:enable Metrics/ParameterLists

  def assign_new_lead(conv_id, assignee_id, team_id, buckets, summary)
    target_agent_id = next_round_robin_agent_id
    summary[:distributed_new_leads] += 1
    buckets[:assign][target_agent_id] << conv_id if assignee_id != target_agent_id
    buckets[:team] << conv_id if team_id.nil? && @default_team.present?
  end

  def next_round_robin_agent_id
    agent_id = new_lead_pool_agent_ids[@rr_index % new_lead_pool_agent_ids.length]
    @rr_index += 1
    agent_id
  end

  def classify_answered(conv_id, assignee_id, responder_id, assign_by_agent, summary)
    if assignee_id == responder_id
      summary[:kept_with_responder] += 1
    else
      summary[:restored_to_last_responder] += 1
      assign_by_agent[responder_id] << conv_id
    end
  end

  def classify_unanswered_legacy(conv_id, assignee_id, unassign_ids, summary)
    if assignee_id.present?
      summary[:unassigned_legacy] += 1
      unassign_ids << conv_id
    else
      summary[:already_unassigned_legacy] += 1
    end
  end

  def new_lead_row?(conv_id, created_at, dir_counts, cutoff)
    return false if created_at < cutoff

    in_count = dir_counts.fetch([conv_id, 'incoming'], 0) + dir_counts.fetch([conv_id, 0], 0)
    out_count = dir_counts.fetch([conv_id, 'outgoing'], 0) + dir_counts.fetch([conv_id, 1], 0)
    in_count.positive? && out_count <= @max_outgoing_messages
  end

  # rubocop:disable Rails/SkipsModelValidations
  def persist_batch_updates(buckets)
    now = Time.current
    buckets[:assign].each { |agent_id, ids| Conversation.where(id: ids).update_all(assignee_id: agent_id, updated_at: now) }
    Conversation.where(id: buckets[:team]).update_all(team_id: @default_team.id, updated_at: now) if buckets[:team].any?
    Conversation.where(id: buckets[:unassign]).update_all(assignee_id: nil, updated_at: now) if buckets[:unassign].any?
  end
  # rubocop:enable Rails/SkipsModelValidations
end
