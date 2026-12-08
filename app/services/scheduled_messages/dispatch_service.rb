class ScheduledMessages::DispatchService
  def initialize(scheduled_message, force_due: false, allow_failed: false)
    @scheduled_message = scheduled_message
    @force_due = force_due
    @allow_failed = allow_failed
  end

  def perform
    return nil if @scheduled_message.blank?

    events = []
    created_message, next_occurrence = dispatch_with_lock(events)
    dispatch_events(events)
    schedule_next_occurrence(next_occurrence)
    created_message
  end

  private

  def dispatch_with_lock(events)
    initial_attempts = @scheduled_message.attempts_count
    @scheduled_message.with_lock do
      next [nil, nil] unless dispatchable?

      if @scheduled_message.hold_on_reply? && (reply_message = find_qualifying_customer_reply)
        ScheduledMessages::ReplySuspensionService.hold_for_reply!(@scheduled_message, reply_message, events)
        next [nil, nil]
      end

      execute_dispatch!(events)
    end
  rescue StandardError => e
    [nil, handle_dispatch_failure(e, initial_attempts, events)]
  end

  def dispatchable?
    valid_status = @scheduled_message.pending? || (@allow_failed && @scheduled_message.failed?)
    valid_status && @scheduled_message.message_id.nil? && (@force_due || @scheduled_message.due_for_sending?)
  end

  def execute_dispatch!(events)
    mark_processing_if_pending!
    created_message = create_conversation_message!
    finalize_scheduled_message!(created_message)
    events << scheduled_message_updated_event
    next_occurrence = advance_series_if_needed!(skip_increment: created_message.failed?, events: events)
    [created_message, next_occurrence]
  end

  def mark_processing_if_pending!
    return unless @scheduled_message.pending?

    @scheduled_message.perform_lifecycle_update!(
      status: :processing,
      processing_started_at: Time.current,
      attempts_count: @scheduled_message.attempts_count + 1
    )
  end

  def create_conversation_message!
    author_user = @scheduled_message.author.is_a?(User) ? @scheduled_message.author : nil
    Messages::MessageBuilder.new(
      author_user,
      @scheduled_message.conversation,
      build_message_params,
      api_token_request: false
    ).perform
  end

  def build_message_params
    params = {
      content: @scheduled_message.content,
      message_type: 'outgoing',
      private: false,
      scheduled_message_id: @scheduled_message.id
    }
    assign_agent_bot_sender(params)
    assign_template_params(params)
    params[:attachments] = [@scheduled_message.attachment.blob.signed_id] if @scheduled_message.attachment.attached?
    params
  end

  def assign_agent_bot_sender(params)
    return unless @scheduled_message.author_type == 'AgentBot' && @scheduled_message.author_id.present?

    params[:sender_type] = 'AgentBot'
    params[:sender_id] = @scheduled_message.author_id
  end

  def assign_template_params(params)
    return if @scheduled_message.template_params.blank?

    normalized = Whatsapp::TemplateParameterConverterService.new(@scheduled_message.template_params.deep_dup, nil).normalize_to_enhanced
    params[:template_params] = normalized
  rescue ArgumentError
    params[:template_params] = @scheduled_message.template_params
  end

  def finalize_scheduled_message!(created_message)
    failed = created_message.failed?
    attempts = @scheduled_message.processing? ? @scheduled_message.attempts_count : @scheduled_message.attempts_count + 1
    @scheduled_message.perform_lifecycle_update!(
      message: created_message,
      status: failed ? :failed : :sent,
      sent_at: failed ? nil : Time.current,
      failed_at: failed ? Time.current : nil,
      failure_reason: failed ? created_message.external_error : nil,
      attempts_count: attempts
    )
  end

  def find_qualifying_customer_reply
    baseline = reply_check_baseline
    candidates = @scheduled_message.conversation.messages
                                   .incoming
                                   .where(private: false)
                                   .without_history_imports
                                   .where(created_at: baseline..)
                                   .reorder(created_at: :desc, id: :desc)
    candidates.find do |msg|
      !msg.historical_import? && !reaction_message?(msg) && effective_message_time(msg) < @scheduled_message.scheduled_at
    end
  end

  def reply_check_baseline
    @scheduled_message.updated_at || @scheduled_message.created_at
  end

  def reaction_message?(message)
    attrs = message.content_attributes
    attrs.is_a?(Hash) && (attrs['is_reaction'] == true || attrs[:is_reaction] == true)
  end

  def effective_message_time(message)
    ScheduledMessages::TimezoneResolver.effective_timestamp(message.external_created_at, fallback: message.created_at)
  end

  def handle_dispatch_failure(error, initial_attempts, events)
    @scheduled_message.with_lock do
      retryable_state = @scheduled_message.pending? || @scheduled_message.processing? || (@allow_failed && @scheduled_message.failed?)
      next nil unless retryable_state && @scheduled_message.message_id.nil?

      reason = error.message.to_s.truncate(500)
      @scheduled_message.perform_lifecycle_update!(
        status: :failed,
        failed_at: Time.current,
        failure_reason: reason,
        attempts_count: [@scheduled_message.attempts_count, initial_attempts + 1].max
      )
      create_failure_activity_message(reason)
      events << scheduled_message_updated_event
      advance_series_if_needed!(skip_increment: true, events: events)
    end
  end

  def advance_series_if_needed!(skip_increment:, events:)
    return nil unless @scheduled_message.recurring_scheduled_message_id.present? && @scheduled_message.next_occurrence_created_at.nil?

    recurring = @scheduled_message.recurring_scheduled_message
    return nil if recurring.blank?

    next_sm = RecurringScheduledMessages::CreateNextOccurrenceService.new(
      recurring_scheduled_message: recurring,
      previous_scheduled_message: @scheduled_message,
      skip_increment: skip_increment
    ).perform
    events << [Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED, { recurring_scheduled_message: recurring, conversation: recurring.conversation }]
    next_sm
  end

  def create_failure_activity_message(reason)
    content = I18n.t('conversations.activity.scheduled_messages.failed', reason: reason, default: "Scheduled message failed to send: #{reason}")
    @scheduled_message.conversation.messages.create!(
      account_id: @scheduled_message.account_id,
      inbox_id: @scheduled_message.inbox_id,
      message_type: :activity,
      content: content
    )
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
