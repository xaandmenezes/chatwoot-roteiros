module Psr::NotificationExtensions
  extend ActiveSupport::Concern

  class_methods do
    def visible_to(user, account)
      records = where(user_id: user.id, account_id: account.id)
      visible_task_ids = Psr::SalesTask.visible_to(user, account).select(:id)

      if Conversations::AssignmentAccess.inbox_id
        visible = Conversations::AssignmentAccess.scope(account.conversations, user, account)
        records.where.not(primary_actor_type: ['Conversation', 'Psr::SalesTask'])
               .or(records.where(primary_actor_type: 'Conversation', primary_actor_id: visible.select(:id)))
               .or(records.where(primary_actor_type: 'Psr::SalesTask', primary_actor_id: visible_task_ids))
      else
        records.where.not(primary_actor_type: 'Psr::SalesTask')
               .or(records.where(primary_actor_type: 'Psr::SalesTask', primary_actor_id: visible_task_ids))
      end
    end
  end

  def deliverable?
    return sales_task_deliverable? if sales_task_notification?

    conversation_deliverable?
  end

  def sales_task_notification?
    Notification::SALES_TASK_NOTIFICATION_TYPES.include?(notification_type)
  end

  private

  def sales_task_deliverable?
    return false if primary_actor.blank?

    task_conversation = primary_actor.conversation
    return true if task_conversation.blank?

    !Conversations::AssignmentAccess.enabled?(task_conversation.inbox) ||
      Conversations::AssignmentAccess.allowed?(task_conversation, user)
  end

  def conversation_deliverable?
    return true unless Conversations::AssignmentAccess.inbox_id && primary_actor_type == 'Conversation'

    conversation.present? && (!Conversations::AssignmentAccess.enabled?(conversation.inbox) ||
      Conversations::AssignmentAccess.allowed?(conversation, user))
  end

  def sales_task_push_message_title
    I18n.t(
      'notifications.notification_title.sales_task_due',
      task_title: primary_actor&.title.to_s,
      contact_name: primary_actor&.contact&.name.presence || ''
    )
  end

  def sales_task_push_message_body
    contact_name = primary_actor&.contact&.name.presence
    task_title = primary_actor&.title.to_s
    contact_name.present? ? "#{contact_name}: #{task_title}" : task_title
  end
end
