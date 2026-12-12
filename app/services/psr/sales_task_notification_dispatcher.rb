class Psr::SalesTaskNotificationDispatcher
  DEFAULT_BATCH_SIZE = 100

  class << self
    def dispatch_due!(batch_size: DEFAULT_BATCH_SIZE)
      now = Time.current
      Psr::SalesTask.pending
                    .where(notified_at: nil)
                    .where('due_at <= ?', now)
                    .find_each(batch_size: batch_size) do |task|
        dispatch_task!(task)
      rescue StandardError => e
        Rails.logger.error("[Psr::SalesTaskNotificationDispatcher] Failed for task=#{task.id}: #{e.class} #{e.message}")
        ChatwootExceptionTracker.new(e, account: task.account).capture_exception
      end
    end

    def dispatch_due_for_user!(account:, user:)
      return if account.blank? || user.blank?

      now = Time.current
      Psr::SalesTask.visible_to(user, account)
                    .pending
                    .where(notified_at: nil)
                    .where('due_at <= ?', now)
                    .ordered_by_due
                    .each do |task|
        dispatch_task!(task)
      rescue StandardError => e
        Rails.logger.error("[Psr::SalesTaskNotificationDispatcher] Failed for task=#{task.id}: #{e.class} #{e.message}")
        ChatwootExceptionTracker.new(e, account: account).capture_exception
      end
    end

    def dispatch_task!(task)
      return nil if task.blank?

      task.with_lock do
        now = Time.current
        next unless due_and_unnotified?(task, now) && user_can_access_task_conversation?(task)

        notification = create_due_notification(task)
        mark_task_notified!(task, now) if notification.present?
        notification
      end
    end

    private

    def due_and_unnotified?(task, now)
      task.pending? && task.notified_at.nil? && task.due_at <= now
    end

    def create_due_notification(task)
      NotificationBuilder.new(
        notification_type: :sales_task_due,
        user: task.user,
        account: task.account,
        primary_actor: task,
        secondary_actor: task.created_by || task.user,
        meta: build_notification_meta(task)
      ).perform
    end

    def mark_task_notified!(task, now)
      # rubocop:disable Rails/SkipsModelValidations
      task.update_columns(notified_at: now)
      # rubocop:enable Rails/SkipsModelValidations
    end

    def user_can_access_task_conversation?(task)
      account_user = AccountUser.find_by(account_id: task.account_id, user_id: task.user_id)
      return false if account_user.blank?
      return true if task.conversation.blank?

      ConversationPolicy.new(
        { user: task.user, account: task.account, account_user: account_user },
        task.conversation
      ).show?
    end

    def build_notification_meta(task)
      {
        sales_task_id: task.id,
        sales_task_title: task.title,
        due_at: task.due_at.iso8601,
        conversation_display_id: task.conversation&.display_id,
        contact_id: task.contact_id
      }
    end
  end
end
