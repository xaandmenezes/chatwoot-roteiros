class Psr::LeadTrackingService
  ACTIVITY_LIMIT = 40

  def initialize(conversation:, user: nil)
    @conversation = conversation
    @account = conversation.account
    @user = user
  end

  def call
    {
      conversation_id: @conversation.display_id,
      current_assignee: serialize_user(@conversation.assignee),
      current_team: @conversation.team ? { id: @conversation.team.id, name: @conversation.team.name } : nil,
      participants: build_participants,
      stage_history: build_stage_history,
      activities: build_activities,
      current_shift: Viari::ShiftService.new(account: @account, user: @user).fetch_current
    }
  end

  private

  def build_participants
    stats = outgoing_message_stats
    stage_actors = stage_actor_stats
    user_ids = (stats.keys + stage_actors.keys + [@conversation.assignee_id]).compact.uniq
    return [] if user_ids.empty?

    users_by_id = @account.users.where(id: user_ids).includes(avatar_attachment: :blob).index_by(&:id)
    participants = user_ids.filter_map do |uid|
      user = users_by_id[uid]
      build_participant_entry(user, stats[uid], stage_actors[uid]) if user
    end
    participants.sort_by { |entry| entry[:last_touch_at] || '' }.reverse
  end

  def build_participant_entry(user, msg_stat, stage_stat)
    first_touch = [msg_stat&.dig(:first_at), stage_stat&.dig(:first_at)].compact.min
    last_touch = [msg_stat&.dig(:last_at), stage_stat&.dig(:last_at)].compact.max
    {
      id: user.id,
      name: user.name,
      thumbnail: user.avatar_url,
      messages_count: msg_stat&.dig(:count).to_i,
      stages_touched: stage_stat&.dig(:stages) || [],
      first_touch_at: first_touch&.iso8601,
      last_touch_at: last_touch&.iso8601,
      is_current_assignee: @conversation.assignee_id == user.id
    }
  end

  def outgoing_message_stats
    rows = @conversation.messages.outgoing
                        .where(sender_type: 'User')
                        .where.not(sender_id: nil)
                        .reorder(nil)
                        .group(:sender_id)
                        .pluck(:sender_id, Arel.sql('COUNT(*)'), Arel.sql('MIN(created_at)'), Arel.sql('MAX(created_at)'))

    rows.each_with_object({}) do |(sender_id, count, min_at, max_at), acc|
      acc[sender_id] = { count: count.to_i, first_at: min_at, last_at: max_at }
    end
  end

  def stage_actor_stats
    transitions.each_with_object({}) { |transition, acc| record_stage_actor(acc, transition) }
  end

  def record_stage_actor(acc, transition)
    actor_id = transition.metadata&.dig('actor_id')&.to_i
    return unless actor_id&.positive?

    entry = (acc[actor_id] ||= { stages: [], first_at: transition.entered_at, last_at: transition.entered_at })
    append_stage_name(entry, transition.stage&.name)
    update_touch_bounds(entry, transition.entered_at)
  end

  def append_stage_name(entry, stage_name)
    entry[:stages] << stage_name if stage_name.present? && entry[:stages].exclude?(stage_name)
  end

  def update_touch_bounds(entry, timestamp)
    entry[:first_at] = [entry[:first_at], timestamp].compact.min
    entry[:last_at] = [entry[:last_at], timestamp].compact.max
  end

  def build_stage_history
    transitions.map do |transition|
      meta = transition.metadata || {}
      {
        id: transition.id,
        stage_name: transition.stage&.name,
        stage_color: transition.stage&.color,
        source: transition.source,
        actor_id: meta['actor_id'],
        actor_name: meta['actor_name'],
        shift_name: meta['shift_name'],
        shift_window: meta['shift_window'],
        shift_attendant_name: meta['shift_attendant_name'],
        entered_at: transition.entered_at&.iso8601,
        exited_at: transition.exited_at&.iso8601
      }
    end
  end

  def build_activities
    @conversation.messages.activity
                 .reorder(created_at: :desc)
                 .limit(ACTIVITY_LIMIT)
                 .map do |msg|
      { id: msg.id, content: msg.content, created_at: msg.created_at.iso8601 }
    end
  end

  def transitions
    @transitions ||= @conversation.psr_stage_transitions.includes(:stage).order(entered_at: :desc, id: :desc).to_a
  end

  def serialize_user(user)
    return nil if user.blank?

    { id: user.id, name: user.name, thumbnail: user.avatar_url }
  end
end
