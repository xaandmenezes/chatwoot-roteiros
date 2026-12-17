class Conversations::UnreadCounts::RestrictedInboxCounter
  pattr_initialize [:account!, :user!]

  def inbox_id
    return @inbox_id if defined?(@inbox_id)

    configured_id = Conversations::AssignmentAccess.inbox_id
    @inbox_id = nil
    return unless configured_id && user_inbox_ids.include?(configured_id)
    return if administrator?

    @inbox_id = configured_id
  end

  def team_restricted_inbox_ids
    return @team_restricted_inbox_ids if defined?(@team_restricted_inbox_ids)

    @team_restricted_inbox_ids = if administrator?
                                   []
                                 else
                                   Conversations::TeamVisibility.restricted_inbox_ids(account) & user_inbox_ids
                                 end
  end

  def inbox_ids
    @inbox_ids ||= ([inbox_id].compact + team_restricted_inbox_ids).uniq
  end

  def perform(counts)
    return counts if inbox_ids.empty?

    # Ownership, team membership, and group membership must be checked against current PostgreSQL rows.
    @unread = visible_restricted_conversations.open.with_unread_incoming
    inbox_counts = @unread.group(:inbox_id).count.transform_keys(&:to_s)
    count = inbox_counts.values.sum
    return counts if count.zero?

    counts.merge(
      all_count: counts.fetch(:all_count) + count,
      inboxes: add_counts(counts.fetch(:inboxes), inbox_counts),
      labels: add_counts(counts.fetch(:labels), label_counts),
      teams: add_counts(counts.fetch(:teams), team_counts)
    )
  end

  private

  def administrator?
    Conversations::AssignmentAccess.administrator?(account.id, user)
  end

  def user_inbox_ids
    @user_inbox_ids ||= user.inboxes.where(account_id: account.id).pluck(:id)
  end

  def visible_restricted_conversations
    scopes = []
    scopes << Conversations::AssignmentAccess.visible_pilot(account, user) if inbox_id.present?
    scopes << Conversations::TeamVisibility.visible_in_restricted(account, user, team_restricted_inbox_ids) if team_restricted_inbox_ids.any?

    scopes.reduce { |combined, scope| combined.or(scope) } || account.conversations.none
  end

  def team_counts
    @unread.where(team_id: user.teams.where(account: account).select(:id)).group(:team_id).count
  end

  def label_counts
    labels = account.labels.where(show_on_sidebar: true).pluck(:title, :id).to_h
    @unread.joins(:labels)
           .where(tags: { name: labels.keys })
           .group('tags.name').distinct.count(:id).transform_keys { |name| labels.fetch(name) }
  end

  def add_counts(legacy_counts, pilot_counts)
    legacy_counts.merge(pilot_counts.stringify_keys) { |_id, legacy_count, pilot_count| legacy_count + pilot_count }
  end
end
