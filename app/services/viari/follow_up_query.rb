class Viari::FollowUpQuery
  MAX_CONVERSATIONS = 300
  MAX_MIN_HOURS = 87_600.0
  LABEL_EXISTS_SQL = <<~SQL.squish
    EXISTS (
      SELECT 1 FROM taggings
      INNER JOIN tags ON tags.id = taggings.tag_id
      WHERE taggings.taggable_id = conversations.id
        AND taggings.taggable_type = 'Conversation'
        AND taggings.context = 'labels'
        AND LOWER(tags.name) IN (?)
    )
  SQL

  def initialize(account:, user:)
    @account = account
    @user = user
  end

  def self.resolve_min_hours(filters)
    min_hours = if filters[:min_hours].present?
                  filters[:min_hours].to_f
                elsif filters[:last_activity_before].present?
                  0.0
                else
                  24.0
                end
    min_hours.clamp(0.0, MAX_MIN_HOURS)
  end

  def call(filters, reference_time: Time.current)
    scope = base_scope(filters)
    scope = apply_dismissed_filter(scope, filters)
    scope = apply_owner_filters(scope, filters)
    scope = apply_date_filters(scope, filters)
    scope = apply_min_hours_filter(scope, filters, reference_time)
    scope = apply_label_filters(scope, filters)
    total = scope.count
    convs = scope.includes(:contact, :assignee, :inbox, :team, :taggings)
                 .reorder(last_activity_at: :desc)
                 .limit(MAX_CONVERSATIONS)
                 .to_a
    [convs, total]
  end

  def set_dismissed(conversation:, dismissed:, reason: nil)
    attrs = (conversation.custom_attributes || {}).deep_dup
    keys = %w[viari_follow_up_dismissed viari_follow_up_dismissed_at viari_follow_up_dismissed_by viari_follow_up_dismissed_reason]
    attrs.except!(*keys)
    if dismissed
      attrs.merge!(
        'viari_follow_up_dismissed' => true, 'viari_follow_up_dismissed_at' => Time.current.iso8601,
        'viari_follow_up_dismissed_by' => @user.name, 'viari_follow_up_dismissed_reason' => reason.to_s.strip.presence
      )
    end
    conversation.update!(custom_attributes: attrs.compact)
    { conversationId: conversation.display_id, dismissed: dismissed }
  end

  private

  def apply_dismissed_filter(scope, filters)
    return scope if ActiveModel::Type::Boolean.new.cast(filters[:include_dismissed])

    scope.where("COALESCE(conversations.custom_attributes->>'viari_follow_up_dismissed', 'false') != 'true'")
  end

  def base_scope(filters)
    rel = Conversations::PermissionFilterService.new(@account.conversations, @user, @account).perform
    rel = Ryze::GroupConversations.filter(rel, account: @account, scope: nil)
    apply_status_filter(rel, filters[:status].presence || 'open')
  end

  def apply_status_filter(rel, status)
    return rel if status == 'all'
    return rel.where(status: [:open, :pending]) if status == 'open_pending'

    rel.where(status: status)
  end

  def apply_owner_filters(scope, filters)
    scope = scope.where(inbox_id: filters[:inbox_id]) if filters[:inbox_id].present?
    scope = scope.where(team_id: filters[:team_id]) if filters[:team_id].present?
    apply_assignee_filter(scope, filters[:assignee_id])
  end

  def apply_assignee_filter(scope, assignee_id)
    return scope if assignee_id.blank?
    return scope.where(assignee_id: nil) if assignee_id == 'unassigned'

    scope.where(assignee_id: assignee_id)
  end

  def apply_date_filters(scope, filters)
    scope = filter_date(scope, 'conversations.last_activity_at', '<', filters[:last_activity_before])
    scope = filter_date(scope, 'conversations.last_activity_at', '>=', filters[:last_activity_after])
    scope = filter_date(scope, 'conversations.created_at', '<', filters[:created_before])
    scope = filter_date(scope, 'conversations.created_at', '>=', filters[:created_after])
    apply_travel_date_filters(scope, filters)
  end

  def apply_min_hours_filter(scope, filters, reference_time)
    return scope if filters[:basis].to_s == 'team_message'

    min_hours = self.class.resolve_min_hours(filters)
    return scope unless min_hours.positive?

    scope.where(last_activity_at: ..(reference_time - min_hours.hours))
  end

  def apply_travel_date_filters(scope, filters)
    travel_filters = [
      ['data_de_chegada', '>=', filters[:arrival_after]],
      ['data_de_chegada', '<=', filters[:arrival_before]],
      ['fim_da_viagem', '>=', filters[:departure_after]],
      ['fim_da_viagem', '<=', filters[:departure_before]]
    ].select { |_, _, value| parse_iso_date(value).present? }
    return scope if travel_filters.empty?

    joined = scope.joins(:contact)
    travel_filters.reduce(joined) do |rel, (key, op, raw)|
      iso = parse_iso_date(raw)
      rel.where("SUBSTRING(contacts.custom_attributes ->> ?, 1, 10) #{op} ?", key, iso)
    end
  end

  def parse_iso_date(value)
    return nil if value.blank?

    Date.iso8601(value.to_s).iso8601
  rescue ArgumentError
    nil
  end

  def filter_date(scope, column, operator, raw_date)
    ts = parse_day_start(raw_date)
    ts ? scope.where("#{column} #{operator} ?", ts) : scope
  end

  def parse_day_start(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)&.beginning_of_day
  rescue ArgumentError
    nil
  end

  def apply_label_filters(scope, filters)
    excluded = normalize_labels(filters[:excluded_labels])
    included = normalize_labels(filters[:included_labels])
    scope = scope.where("NOT #{LABEL_EXISTS_SQL}", excluded) if excluded.any?
    scope = scope.where(LABEL_EXISTS_SQL, included) if included.any?
    scope
  end

  def normalize_labels(raw)
    Array(raw).map { |l| l.to_s.strip.downcase }.compact_blank.uniq
  end
end
