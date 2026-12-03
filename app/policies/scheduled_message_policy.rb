class ScheduledMessagePolicy < ApplicationPolicy
  def index?
    permitted?
  end

  def show?
    permitted?
  end

  def create?
    permitted?
  end

  def update?
    permitted?
  end

  def destroy?
    permitted?
  end

  def cancel?
    permitted?
  end

  def retry?
    permitted?
  end

  class Scope < ApplicationPolicy::Scope
    def resolve
      return scope.none unless account.present? && (user.is_a?(AgentBot) || account_user.present?)

      scoped = scope.where(account_id: account.id)
      return scoped if account_user&.administrator?

      scoped.where(conversation_id: accessible_conversations.select(:id))
    end

    private

    def accessible_conversations
      relation = account.conversations
      return bot_accessible_conversations(relation) if user.is_a?(AgentBot)

      base = relation.where(inbox_id: user.inboxes.where(account_id: account.id).select(:id))
                     .or(relation.where(team_id: user.teams.where(account_id: account.id).select(:id)))
      Conversations::AssignmentAccess.scope(base, user, account)
    end

    def bot_accessible_conversations(relation)
      restricted_inbox_id = Conversations::AssignmentAccess.inbox_id
      return relation unless restricted_inbox_id

      allowed_inboxes = AgentBotInbox.active.where(account_id: account.id, agent_bot_id: user.id).select(:inbox_id)
      relation.where.not(inbox_id: restricted_inbox_id).or(relation.where(inbox_id: allowed_inboxes))
    end
  end

  private

  def permitted?
    return false unless account_member_or_bot?
    return true if record.is_a?(Class)

    same_account? && conversation_accessible?
  end

  def account_member_or_bot?
    account.present? && (user.is_a?(AgentBot) || account_user.present?)
  end

  def same_account?
    record.respond_to?(:account_id) && record.account_id == account.id
  end

  def conversation_accessible?
    conversation = record.respond_to?(:conversation) ? record.conversation : nil
    return false if conversation.blank? || conversation.account_id != account.id

    ConversationPolicy.new(user_context, conversation).show?
  end
end

ScheduledMessagePolicy.prepend_mod_with('ScheduledMessagePolicy')
