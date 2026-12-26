class Conversations::TeamVisibility
  class << self
    def restricted_inbox_ids(account)
      return [] if account.blank?

      scope = account.inboxes.where(restrict_visibility_by_team: true)
      assignment_inbox_id = Conversations::AssignmentAccess.inbox_id
      scope = scope.where.not(id: assignment_inbox_id) if assignment_inbox_id
      scope.pluck(:id)
    end

    def enabled?(inbox)
      record = inbox.is_a?(Inbox) ? inbox : Inbox.find_by(id: inbox)
      return false unless record&.restrict_visibility_by_team?

      !Conversations::AssignmentAccess.enabled?(record)
    end

    def allowed?(conversation, user)
      return true unless enabled?(conversation.inbox)
      return false unless user.is_a?(User)

      role = account_role(conversation.account_id, user)
      return true if role == 'administrator'
      return false unless role == 'agent'

      agent_allowed?(conversation, user)
    end

    def scope(relation, user, account)
      return relation unless user.is_a?(User)
      return relation if administrator?(account.id, user)

      restricted_ids = restricted_inbox_ids(account)
      return relation if restricted_ids.empty?

      outside = relation.where.not(inbox_id: restricted_ids)
      visible = visible_in_restricted(account, user, restricted_ids)
      outside.or(relation.where(id: visible.select(:id)))
    end

    def visible_in_restricted(account, user, restricted_ids = restricted_inbox_ids(account))
      return account.conversations.none if restricted_ids.empty? || !user.is_a?(User)

      role = account_role(account.id, user)
      base_all = account.conversations.where(inbox_id: restricted_ids)
      return base_all if role == 'administrator'
      return base_all.none unless role == 'agent'

      restricted_scope_for_agent(account, user, restricted_ids, base_all)
    end

    def recipients(conversation)
      account = conversation.account
      account_users = account.account_users
      inbox_members = conversation.inbox.inbox_members

      unless group?(conversation)
        allowed_ids = allowed_inbox_member_ids(conversation, inbox_members)
        inbox_members = inbox_members.where(user_id: allowed_ids)
      end

      permitted = account_users.administrator.or(account_users.where(user_id: inbox_members.select(:user_id)))
      User.where(id: permitted.select(:user_id))
    end

    def revoked_users(conversation, previous_team_id: nil, previous_assignee_id: nil, candidate_user_ids: [])
      return User.none unless enabled?(conversation.inbox) && !group?(conversation)

      candidate_ids = candidate_revocation_ids(previous_team_id, previous_assignee_id, candidate_user_ids)
      return User.none if candidate_ids.empty?

      revoked_ids = compute_revoked_ids(conversation, candidate_ids)
      revoked_ids.empty? ? User.none : User.where(id: revoked_ids)
    end

    def group?(conversation)
      Ryze::GroupConversations.group?(conversation)
    end

    def administrator?(account_id, user)
      account_role(account_id, user) == 'administrator'
    end

    private

    def agent_allowed?(conversation, user)
      return false unless InboxMember.exists?(inbox_id: conversation.inbox_id, user_id: user.id)
      return true if group?(conversation) || conversation.assignee_id == user.id || Conversations::SharedAccess.shared_with?(conversation, user)
      return false if conversation.team_id.blank?

      TeamMember.exists?(team_id: conversation.team_id, user_id: user.id)
    end

    def restricted_scope_for_agent(account, user, restricted_ids, base_all)
      member_inbox_ids = InboxMember.where(inbox_id: restricted_ids, user_id: user.id).pluck(:inbox_id)
      return base_all.none if member_inbox_ids.empty?

      base = account.conversations.where(inbox_id: member_inbox_ids)
      scoped = base.assigned_to(user)
      scoped = scoped.or(base.where(id: Conversations::SharedAccess.shared_conversation_ids_for(account, user)))
      team_ids = TeamMember.joins(:team).where(user_id: user.id, teams: { account_id: account.id }).pluck(:team_id)
      scoped = scoped.or(base.where(team_id: team_ids)) if team_ids.any?

      group_relation = group_scope_for(account, member_inbox_ids)
      group_relation ? scoped.or(base.where(id: group_relation.select(:id))) : scoped
    end

    def candidate_revocation_ids(previous_team_id, previous_assignee_id, candidate_user_ids = [])
      ids = Array(candidate_user_ids).compact
      ids << previous_assignee_id if previous_assignee_id.present?
      ids.concat(TeamMember.where(team_id: previous_team_id).pluck(:user_id)) if previous_team_id.present?
      ids.uniq
    end

    def compute_revoked_ids(conversation, candidate_ids)
      admin_ids = conversation.account.account_users.administrator.pluck(:user_id)
      inbox_members = conversation.inbox.inbox_members
      still_allowed_ids = allowed_inbox_member_ids(conversation, inbox_members).pluck(:user_id)
      inbox_members.where(user_id: candidate_ids).pluck(:user_id) - admin_ids - still_allowed_ids
    end

    def group_scope_for(account, member_inbox_ids)
      ryze_inbox = Ryze::GroupConversations.inbox(account)
      return unless ryze_inbox && member_inbox_ids.include?(ryze_inbox.id)

      Ryze::GroupConversations.scope(account)
    end

    def allowed_inbox_member_ids(conversation, inbox_members)
      user_ids = Conversations::SharedAccess.user_ids_for(conversation)
      user_ids << conversation.assignee_id if conversation.assignee_id.present?
      user_ids.concat(TeamMember.where(team_id: conversation.team_id).pluck(:user_id)) if conversation.team_id.present?
      return inbox_members.none.select(:user_id) if user_ids.empty?

      inbox_members.where(user_id: user_ids.uniq).select(:user_id)
    end

    def account_role(account_id, user)
      AccountUser.find_by(account_id: account_id, user_id: user.id)&.role if user.is_a?(User)
    end
  end
end
