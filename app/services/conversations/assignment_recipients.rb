# Audience for dashboard events in the assignment-restricted inbox.
class Conversations::AssignmentRecipients
  def self.users(conversation)
    account_users = conversation.account.account_users
    members = conversation.inbox.inbox_members
    unless Conversations::AssignmentAccess.group?(conversation)
      allowed_ids = ([conversation.assignee_id] + Conversations::SharedAccess.user_ids_for(conversation)).compact.uniq
      members = members.where(supervisor: true).or(members.where(user_id: allowed_ids))
    end

    permitted = account_users.administrator.or(account_users.where(user_id: members.select(:user_id)))
    User.where(id: permitted.select(:user_id))
  end
end
