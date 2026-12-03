class ScheduledMessages::RetryService
  def initialize(scheduled_message)
    @scheduled_message = scheduled_message
  end

  def perform
    return { ok: false, error_code: :not_failed } if @scheduled_message.blank?

    events = []
    outcome, next_occurrence, enqueue_reply_message_id = execute_locked_retry(events)
    return dispatch_without_message(allow_failed: outcome == :dispatch_case_a_in_place) if dispatch_case_a?(outcome)

    ::SendReplyJob.perform_later(enqueue_reply_message_id) if enqueue_reply_message_id.present?
    dispatch_events(events)
    schedule_next_occurrence(next_occurrence)
    outcome
  end

  private

  def execute_locked_retry(events)
    @scheduled_message.with_lock do
      next [{ ok: false, error_code: :not_failed }, nil, nil] unless @scheduled_message.failed?
      next [prepare_retry_without_message, nil, nil] if @scheduled_message.message_id.nil?

      retry_existing_message!(events)
    end
  end

  def prepare_retry_without_message
    return :dispatch_case_a_in_place if active_series_occurrence_exists?

    @scheduled_message.perform_lifecycle_update!(skip_future_validation: true, status: :pending, failed_at: nil, failure_reason: nil)
    :dispatch_case_a
  end

  def dispatch_case_a?(outcome)
    outcome == :dispatch_case_a || outcome == :dispatch_case_a_in_place
  end

  def active_series_occurrence_exists?
    return false if @scheduled_message.recurring_scheduled_message_id.blank?

    ScheduledMessage.where(recurring_scheduled_message_id: @scheduled_message.recurring_scheduled_message_id)
                    .where.not(id: @scheduled_message.id)
                    .exists?(status: [:pending, :processing])
  end

  def dispatch_without_message(allow_failed: false)
    ScheduledMessages::DispatchService.new(@scheduled_message, force_due: true, allow_failed: allow_failed).perform
    @scheduled_message.reload
    if @scheduled_message.failed?
      { ok: false, error_code: :delivery_failed, scheduled_message: @scheduled_message }
    else
      { ok: true, scheduled_message: @scheduled_message }
    end
  end

  def retry_existing_message!(events)
    message = @scheduled_message.message
    return [{ ok: false, error_code: :message_not_found }, nil, nil] if message.blank?
    return sync_already_delivered!(events) if message.sent? || message.delivered? || message.read?
    return retry_ryze_direct!(message, events) if Ryze::OutboundDelivery.direct?(message)

    retry_standard_channel!(message, events)
  end

  def sync_already_delivered!(events)
    @scheduled_message.perform_lifecycle_update!(
      status: :sent,
      sent_at: @scheduled_message.sent_at || Time.current,
      failed_at: nil,
      failure_reason: nil
    )
    events << scheduled_message_updated_event
    next_occurrence = ensure_next_occurrence!(events)
    [{ ok: true, scheduled_message: @scheduled_message }, next_occurrence, nil]
  end

  def retry_ryze_direct!(message, events)
    return [{ ok: false, error_code: :ryze_retry_unavailable }, nil, nil] unless Ryze::OutboundDelivery.retry_rejected!(message)

    @scheduled_message.perform_lifecycle_update!(
      status: :sent,
      sent_at: Time.current,
      failed_at: nil,
      failure_reason: nil,
      attempts_count: @scheduled_message.attempts_count + 1
    )
    events << scheduled_message_updated_event
    next_occurrence = ensure_next_occurrence!(events)
    [{ ok: true, scheduled_message: @scheduled_message }, next_occurrence, nil]
  end

  def retry_standard_channel!(message, events)
    if message.external_error == Ryze::AudioDelivery::UNKNOWN_ERROR && Ryze::AudioDelivery.applies?(message)
      return [{ ok: false, error_code: :ryze_retry_unavailable }, nil, nil]
    end

    updated = Messages::StatusUpdateService.new(message, 'sent', source: :agent_retry).perform
    return [{ ok: false, error_code: :retry_unavailable }, nil, nil] unless updated

    clear_external_source_id!(message)
    @scheduled_message.perform_lifecycle_update!(
      status: :sent,
      sent_at: Time.current,
      failed_at: nil,
      failure_reason: nil,
      attempts_count: @scheduled_message.attempts_count + 1
    )
    events << scheduled_message_updated_event
    next_occurrence = ensure_next_occurrence!(events)
    [{ ok: true, scheduled_message: @scheduled_message }, next_occurrence, message.id]
  end

  def clear_external_source_id!(message)
    return if @scheduled_message.inbox.api? || @scheduled_message.inbox.web_widget? || message.source_id.blank?

    message.update!(source_id: nil)
  end

  def ensure_next_occurrence!(events)
    return nil unless @scheduled_message.recurring_scheduled_message_id.present? && @scheduled_message.next_occurrence_created_at.nil?

    recurring = @scheduled_message.recurring_scheduled_message
    return nil if recurring.blank?

    next_sm = RecurringScheduledMessages::CreateNextOccurrenceService.new(
      recurring_scheduled_message: recurring,
      previous_scheduled_message: @scheduled_message,
      skip_increment: false
    ).perform
    events << [Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, { recurring_scheduled_message: recurring, conversation: recurring.conversation }]
    next_sm
  end

  def scheduled_message_updated_event
    [Events::Types::SCHEDULED_MESSAGE_UPDATED, { scheduled_message: @scheduled_message, conversation: @scheduled_message.conversation }]
  end

  def dispatch_events(events)
    events.each do |event_name, payload|
      Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, **payload)
    end
  end

  def schedule_next_occurrence(next_occurrence)
    return if next_occurrence.blank?

    ScheduledMessages::SendScheduledMessageJob.set(wait_until: next_occurrence.scheduled_at).perform_later(next_occurrence.id)
  end
end
