module Contacts
  module PiiVisibility
    module_function

    def can_view_phone?(user:, account:)
      return true if user.blank? || account.blank?
      return true unless user.is_a?(User)

      cache = (Current.contact_phone_visibility_cache ||= {})
      key = [account.id, user.id]
      return cache[key] if cache.key?(key)

      cache[key] = compute_can_view_phone?(user: user, account: account)
    end

    def current_user_can_view_phone?(account: Current.account)
      can_view_phone?(user: Current.user, account: account)
    end

    def restricted_pubsub_tokens(tokens:, account_id:)
      return Set.new if tokens.blank? || account_id.blank?

      token_list = Array(tokens).compact.uniq
      return Set.new if token_list.empty?

      User.where(pubsub_token: token_list)
          .joins(:account_users)
          .where(account_users: { account_id: account_id })
          .where.not(account_users: { role: AccountUser.roles[:administrator] })
          .joins(team_members: :team)
          .where(teams: { account_id: account_id, hide_contact_phone: true })
          .distinct
          .pluck(:pubsub_token)
          .to_set
    end

    def compute_can_view_phone?(user:, account:)
      account_user = if Current.account_user&.account_id == account.id && Current.account_user&.user_id == user.id
                       Current.account_user
                     else
                       AccountUser.find_by(account_id: account.id, user_id: user.id)
                     end
      return true if account_user&.administrator?

      !Team.joins(:team_members)
           .where(account_id: account.id, hide_contact_phone: true, team_members: { user_id: user.id })
           .exists?
    end
    private_class_method :compute_can_view_phone?
  end
end
