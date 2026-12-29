class Conversations::SharedAccess
  class << self
    def user_ids_for(conversation)
      return [] if conversation.blank? || conversation.new_record?

      ConversationParticipant.where(conversation_id: conversation.id, shared_access: true).pluck(:user_id)
    end

    def user_ids_by_conversation(conversations)
      ids = Array(conversations).filter_map(&:id).uniq
      return {} if ids.empty?

      ConversationParticipant.where(conversation_id: ids, shared_access: true)
                             .pluck(:conversation_id, :user_id)
                             .each_with_object(Hash.new { |h, k| h[k] = [] }) do |(conv_id, uid), acc|
                               acc[conv_id] << uid
                             end
    end

    def shared_with?(conversation, user)
      return false if conversation.blank? || !user.is_a?(User)

      ConversationParticipant.exists?(conversation_id: conversation.id, user_id: user.id, shared_access: true)
    end

    def shared_conversation_ids_for(account, user)
      ConversationParticipant.where(account_id: account.id, user_id: user.id, shared_access: true).select(:conversation_id)
    end

    def visible_participants(conversation)
      return conversation.conversation_participants unless restricted_inbox?(conversation.inbox)

      scope = conversation.conversation_participants.where(shared_access: true)
      return scope if conversation.assignee_id.blank?

      scope.or(conversation.conversation_participants.where(user_id: conversation.assignee_id))
    end

    def mine_scope(relation, user, account: nil)
      relation.where(Arel.sql(mine_filter_sql_for_user(user.id, account: account)))
    end

    def mine_filter_sql_for_user(user_id, account: nil)
      base_sql = base_mine_filter_sql_for_user(user_id)
      return base_sql if account.blank? || Ryze::GroupConversations.inbox(account).blank?

      group_ids_sql = Ryze::GroupConversations.scope(account).select(:id).to_sql
      "(#{base_sql} OR conversations.id IN (#{group_ids_sql}))"
    end

    def grant!(conversation, user_id)
      return if conversation.blank? || user_id.blank?
      return unless eligible_user?(conversation, user_id)

      participant = conversation.conversation_participants.find_or_initialize_by(user_id: user_id)
      participant.account_id = conversation.account_id
      participant.shared_access = true
      participant.save!
      participant
    rescue ActiveRecord::RecordNotUnique
      conversation.conversation_participants.where(user_id: user_id).update_all(shared_access: true) # rubocop:disable Rails/SkipsModelValidations
      conversation.conversation_participants.find_by(user_id: user_id)
    end

    def revoke!(conversation, user_id)
      return if conversation.blank? || user_id.blank?

      conversation.conversation_participants
                  .where(user_id: user_id, shared_access: true)
                  .update_all(shared_access: false) # rubocop:disable Rails/SkipsModelValidations
    end

    def revoke_all!(conversation)
      return [] if conversation.blank?

      scope = conversation.conversation_participants.where(shared_access: true)
      revoked_ids = scope.pluck(:user_id)
      return [] if revoked_ids.empty?

      scope.update_all(shared_access: false) # rubocop:disable Rails/SkipsModelValidations
      invalidator = ::Conversations::UnreadCounts::FilteredCountInvalidator.new(conversation.account)
      revoked_ids.each { |uid| invalidator.user_visibility_changed!(user_id: uid) }
      revoked_ids
    end

    def post_sale_team?(account, team)
      return false if account.blank? || team.blank?

      configured_id = Viari::Settings.new(account).post_sale_team_id
      return team.id == configured_id if configured_id.present?

      Psr::CommercialSetupService.aligned_teams(account)[:post_sale]&.id == team.id
    end

    def restricted_inbox?(inbox)
      return false if inbox.blank?

      Conversations::AssignmentAccess.enabled?(inbox) || Conversations::TeamVisibility.enabled?(inbox)
    end

    def notify_revoked_users(conversation, removed_user_ids)
      ids = Array(removed_user_ids).compact.uniq
      return if ids.empty? || !restricted_inbox?(conversation.inbox)

      revoked_tokens = revoked_pubsub_tokens(conversation, ids)
      return if revoked_tokens.blank?

      payload = { conversation_id: conversation.display_id, soft: true, account_id: conversation.account_id }
      ActionCableBroadcastJob.perform_later(revoked_tokens, 'conversation.access_revoked', payload)
    end

    def notify_extra_revoked_users(conversation, revoked_ids, previous_changes)
      ids = Array(revoked_ids).compact.uniq
      return if ids.empty?

      already_notified = [previous_changes.dig('assignee_id', 0)].compact
      previous_team_id = previous_changes.dig('team_id', 0)
      if previous_team_id.present? && Conversations::TeamVisibility.enabled?(conversation.inbox)
        already_notified.concat(TeamMember.where(team_id: previous_team_id).pluck(:user_id))
      end
      notify_revoked_users(conversation, ids - already_notified)
    end

    def broadcast_conversation_updated(conversation)
      tokens = dashboard_tokens(conversation)
      return if tokens.blank?

      payload = conversation.push_event_data.merge(account_id: conversation.account_id)
      audiences = restricted_inbox?(conversation.inbox) ? { restricted_conversation_id: conversation.id } : {}
      ActionCableBroadcastJob.perform_later(tokens, Events::Types::CONVERSATION_UPDATED, payload, **audiences)
    end

    private

    def base_mine_filter_sql_for_user(user_id)
      ActiveRecord::Base.sanitize_sql_array(
        [
          '(conversations.assignee_id = :user_id OR EXISTS (' \
          'SELECT 1 FROM conversation_participants cp ' \
          'WHERE cp.conversation_id = conversations.id ' \
          'AND cp.account_id = conversations.account_id ' \
          'AND cp.user_id = :user_id ' \
          'AND cp.shared_access = TRUE))',
          { user_id: user_id }
        ]
      )
    end

    def dashboard_tokens(conversation)
      agent_tokens = conversation.inbox.members.pluck(:pubsub_token)
      admin_tokens = conversation.account.administrators.pluck(:pubsub_token)
      (agent_tokens + admin_tokens).uniq
    end

    def eligible_user?(conversation, user_id)
      conversation.inbox.inbox_members.exists?(user_id: user_id) ||
        conversation.account.account_users.exists?(user_id: user_id, role: :administrator)
    end

    def revoked_pubsub_tokens(conversation, user_ids)
      if Conversations::AssignmentAccess.enabled?(conversation.inbox)
        revoked_assignment_access_tokens(conversation, user_ids)
      else
        Conversations::TeamVisibility.revoked_users(conversation, candidate_user_ids: user_ids).pluck(:pubsub_token)
      end
    end

    def revoked_assignment_access_tokens(conversation, user_ids)
      conversation.account.users.where(id: user_ids).filter_map do |user|
        user.pubsub_token unless Conversations::AssignmentAccess.allowed?(conversation, user)
      end
    end
  end
end
