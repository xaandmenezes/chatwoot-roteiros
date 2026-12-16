class Psr::TeamVisibility::LegacyCleanupService
  DEFAULT_BATCH_SIZE = 500

  def initialize(account_id:, inbox_id:, exclude_team_ids: [], apply: false, batch_size: DEFAULT_BATCH_SIZE)
    @account = Account.find(account_id)
    @inbox = @account.inboxes.find(inbox_id)
    @exclude_team_ids = Array(exclude_team_ids).map(&:to_i).select(&:positive?).uniq
    @apply = ActiveModel::Type::Boolean.new.cast(apply)
    @batch_size = batch_size
  end

  def perform
    scope = target_scope
    summary = {
      dry_run: !@apply,
      account_id: @account.id,
      inbox_id: @inbox.id,
      exclude_team_ids: @exclude_team_ids,
      total_matched: scope.count,
      with_assignee_count: scope.where.not(assignee_id: nil).count,
      with_team_count: scope.where.not(team_id: nil).count,
      updated_count: 0
    }
    return summary unless @apply && summary[:total_matched].positive?

    updated_count = clear_in_batches(scope)
    invalidate_caches
    summary.merge(updated_count: updated_count)
  end

  private

  def target_scope
    base = @inbox.conversations.where(account_id: @account.id)
    groups = Ryze::GroupConversations.scope(@account, inbox_id: @inbox.id)
    base = base.where.not(id: groups.select(:id))
    base = base.where(team_id: nil).or(base.where.not(team_id: @exclude_team_ids)) if @exclude_team_ids.any?
    base.where.not(assignee_id: nil).or(base.where.not(team_id: nil))
  end

  def clear_in_batches(scope)
    updated = 0
    now = Time.current
    scope.in_batches(of: @batch_size) do |batch|
      # rubocop:disable Rails/SkipsModelValidations
      updated += batch.update_all(assignee_id: nil, team_id: nil, updated_at: now)
      # rubocop:enable Rails/SkipsModelValidations
    end
    updated
  end

  def invalidate_caches
    ::Conversations::UnreadCounts::FilteredCountInvalidator.new(@account).conversation_changed!
  end
end
