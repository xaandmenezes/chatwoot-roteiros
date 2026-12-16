module InboxTeamVisibility
  extend ActiveSupport::Concern

  included do
    belongs_to :default_team, class_name: 'Team', optional: true

    validate :default_team_belongs_to_account
    after_update_commit :invalidate_team_visibility_caches, if: :saved_change_to_restrict_visibility_by_team?
  end

  private

  def default_team_belongs_to_account
    return if default_team_id.blank?
    return if account.present? && account.teams.exists?(id: default_team_id)

    errors.add(:default_team_id, :invalid)
  end

  def invalidate_team_visibility_caches
    return if account.blank?

    user_ids = (inbox_members.pluck(:user_id) + account.account_users.administrator.pluck(:user_id)).uniq
    invalidator = ::Conversations::UnreadCounts::FilteredCountInvalidator.new(account)
    invalidator.conversation_changed!
    invalidator.users_visibility_changed!(user_ids: user_ids)
    update_account_cache
  end
end
