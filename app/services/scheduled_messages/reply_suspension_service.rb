class ScheduledMessages::ReplySuspensionService
  def self.hold_for_reply!(scheduled_message, reply_message, events)
    new(reply_message).hold_single_with_series!(scheduled_message, events)
  end

  def self.suspend_for_reply!(reply_message)
    new(reply_message).suspend_all!
  end

  def initialize(reply_message)
    @reply = reply_message
    @conversation = reply_message.conversation
    @reply_time = ScheduledMessages::TimezoneResolver.effective_timestamp(
      @reply.external_created_at,
      fallback: @reply.created_at || Time.current
    )
  end

  def hold_single_with_series!(scheduled_message, events)
    hold_scheduled_message!(scheduled_message, events)
    recurring = scheduled_message.recurring_scheduled_message
    if recurring&.active? && recurring.hold_on_reply?
      cancel_series!(recurring, events, [])
      create_series_cancelled_activity
    else
      create_single_held_activity
    end
  end

  def suspend_all!
    events = []
    held_standalone = []
    cancelled_series_ids = []

    suspend_pending_candidates!(events, held_standalone, cancelled_series_ids)
    cancel_remaining_active_series!(events, cancelled_series_ids)
    create_summary_activities(held_standalone, cancelled_series_ids)
    dispatch_events(events)
  end

  private

  def suspend_pending_candidates!(events, held_standalone, cancelled_series_ids)
    pending_holdable_messages.find_each do |scheduled_message|
      scheduled_message.with_lock do
        next unless holdable_pending?(scheduled_message)

        hold_scheduled_message!(scheduled_message, events)
        recurring = scheduled_message.recurring_scheduled_message
        if recurring&.active? && recurring.hold_on_reply?
          cancel_series!(recurring, events, cancelled_series_ids)
        else
          held_standalone << scheduled_message
        end
      end
    end
  end

  def holdable_pending?(scheduled_message)
    scheduled_message.pending? &&
      scheduled_message.hold_on_reply? &&
      scheduled_message.scheduled_at.present? &&
      scheduled_message.scheduled_at > @reply_time
  end

  def cancel_remaining_active_series!(events, cancelled_series_ids)
    scope = @conversation.recurring_scheduled_messages.active.where(hold_on_reply: true)
    scope = scope.where.not(id: cancelled_series_ids) if cancelled_series_ids.any?

    scope.find_each do |recurring|
      cancel_series!(recurring, events, cancelled_series_ids)
    end
  end

  def cancel_series!(recurring, events, cancelled_series_ids)
    return if cancelled_series_ids.include?(recurring.id)

    recurring.with_lock do
      next unless recurring.active? && recurring.hold_on_reply?

      recurring.perform_lifecycle_update!(status: :cancelled, cancelled_at: Time.current, cancellation_reason: 'customer_replied')
      cancelled_series_ids << recurring.id
      events << recurring_updated_event(recurring)
      hold_series_pending_messages!(recurring, events)
    end
  end

  def hold_series_pending_messages!(recurring, events)
    recurring.scheduled_messages.pending.where(ScheduledMessage.arel_table[:scheduled_at].gt(@reply_time)).find_each do |pending_sm|
      pending_sm.with_lock do
        next unless pending_sm.pending?

        hold_scheduled_message!(pending_sm, events)
      end
    end
  end

  def hold_scheduled_message!(scheduled_message, events)
    scheduled_message.perform_lifecycle_update!(
      status: :held,
      held_at: Time.current,
      held_by_message_id: @reply.id,
      status_reason: 'customer_replied'
    )
    events << scheduled_message_updated_event(scheduled_message)
  end

  def pending_holdable_messages
    @conversation.scheduled_messages
                 .pending
                 .where(hold_on_reply: true)
                 .where(ScheduledMessage.arel_table[:scheduled_at].gt(@reply_time))
  end

  def create_summary_activities(held_standalone, cancelled_series_ids)
    cancelled_series_ids.uniq.each { create_series_cancelled_activity }
    held_standalone.each { create_single_held_activity }
  end

  def create_series_cancelled_activity
    create_activity('recurring_scheduled_messages.cancelled_on_reply',
                    'Recurring scheduled message cancelled because the customer replied')
  end

  def create_single_held_activity
    create_activity('scheduled_messages.held_on_reply',
                    'Scheduled message held because the customer replied')
  end

  def create_activity(key, default_message)
    @conversation.messages.create!(
      account_id: @reply.account_id,
      inbox_id: @reply.inbox_id,
      message_type: :activity,
      content: I18n.t("conversations.activity.#{key}", default: default_message)
    )
  end

  def scheduled_message_updated_event(scheduled_message)
    [Events::Types::SCHEDULED_MESSAGE_UPDATED, { scheduled_message: scheduled_message, conversation: @conversation }]
  end

  def recurring_updated_event(recurring)
    [Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, { recurring_scheduled_message: recurring, conversation: @conversation }]
  end

  def dispatch_events(events)
    events.each do |event_name, payload|
      Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, **payload)
    end
  end
end
