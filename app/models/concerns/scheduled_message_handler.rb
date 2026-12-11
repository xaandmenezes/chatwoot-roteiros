module ScheduledMessageHandler
  extend ActiveSupport::Concern

  included do
    after_update_commit :sync_scheduled_message_delivery_status, if: :should_sync_scheduled_message_status?
    after_create_commit :suspend_scheduled_messages_on_customer_reply, if: :should_suspend_scheduled_messages_on_reply?
  end

  private

  def should_sync_scheduled_message_status?
    return false if activity?

    saved_change_to_status? || saved_ryze_delivery_confirmation?
  end

  def saved_ryze_delivery_confirmation?
    return false unless saved_change_to_additional_attributes? && confirmed_ryze_delivery?

    before_attrs = saved_change_to_additional_attributes.first
    was_outbound_confirmed = before_attrs&.dig(Ryze::OutboundDelivery::DELIVERY_KEY, 'state') == 'confirmed'
    was_audio_confirmed = %w[sent delivered read].include?(before_attrs&.fetch(Ryze::AudioDelivery::STATUS_KEY, nil))
    !was_outbound_confirmed && !was_audio_confirmed
  end

  def should_suspend_scheduled_messages_on_reply?
    incoming? && !private? && !historical_import? && !ryze_reaction_message?
  end

  def ryze_reaction_message?
    content_attributes.is_a?(Hash) && (content_attributes['is_reaction'] == true || content_attributes[:is_reaction] == true)
  end

  def sync_scheduled_message_delivery_status
    scheduled_message = ScheduledMessage.find_by(message_id: id)
    return if scheduled_message.blank?

    events = []
    scheduled_message.with_lock { sync_locked_scheduled_message(scheduled_message, events) }
    events.each { |event_name, payload| Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, **payload) }
  end

  def sync_locked_scheduled_message(scheduled_message, events)
    if failed?
      sync_failed_scheduled_message!(scheduled_message, events)
    elsif delivered? || read? || confirmed_ryze_delivery?
      sync_delivered_scheduled_message!(scheduled_message, events)
    end
  end

  def confirmed_ryze_delivery?
    sent? && (Ryze::OutboundDelivery.confirmed?(self) || Ryze::AudioDelivery.confirmed?(self))
  end

  def sync_failed_scheduled_message!(scheduled_message, events)
    reason = external_error.presence || I18n.t('errors.scheduled_messages.delivery_failed', default: 'Message delivery failed')
    return if scheduled_message.failed? && scheduled_message.failure_reason == reason

    scheduled_message.perform_lifecycle_update!(status: :failed, failed_at: Time.current, failure_reason: reason)
    create_scheduled_failure_activity(reason)
    events << [Events::Types::SCHEDULED_MESSAGE_UPDATED, { scheduled_message: scheduled_message, conversation: conversation }]
  end

  def sync_delivered_scheduled_message!(scheduled_message, events)
    return unless scheduled_message.failed? || scheduled_message.processing?

    scheduled_message.perform_lifecycle_update!(
      status: :sent,
      sent_at: scheduled_message.sent_at || Time.current,
      failed_at: nil,
      failure_reason: nil
    )
    events << [Events::Types::SCHEDULED_MESSAGE_UPDATED, { scheduled_message: scheduled_message, conversation: conversation }]
  end

  def create_scheduled_failure_activity(reason)
    content = I18n.t('conversations.activity.scheduled_messages.failed', reason: reason, default: "Scheduled message failed to send: #{reason}")
    conversation.messages.create!(
      account_id: account_id,
      inbox_id: inbox_id,
      message_type: :activity,
      content: content
    )
  end

  def suspend_scheduled_messages_on_customer_reply
    ScheduledMessages::ReplySuspensionService.suspend_for_reply!(self)
  end
end
