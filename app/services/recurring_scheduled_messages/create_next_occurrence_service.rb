class RecurringScheduledMessages::CreateNextOccurrenceService
  MAX_CATCH_UP_STEPS = 1000

  def initialize(recurring_scheduled_message:, previous_scheduled_message:, skip_increment: false)
    @recurring = recurring_scheduled_message
    @previous = previous_scheduled_message
    @skip_increment = skip_increment
  end

  def perform
    return nil if @recurring.blank? || @previous.blank?

    @recurring.with_lock do
      @previous.reload
      next nil unless eligible_for_next_occurrence?

      @recurring.perform_lifecycle_update!(occurrences_sent: @recurring.occurrences_sent + 1) unless @skip_increment
      next_date = calculate_next_date
      if series_completed?(next_date)
        complete_series!
        next nil
      end

      create_next_scheduled_message!(next_date)
    end
  end

  private

  def eligible_for_next_occurrence?
    @recurring.active? &&
      @previous.next_occurrence_created_at.nil? &&
      !@recurring.scheduled_messages.exists?(status: [:pending, :processing])
  end

  def calculate_next_date
    reference_date = @previous.scheduled_at || Time.current
    steps = 0
    candidate = next_step_date(reference_date)

    while candidate.present? && candidate <= Time.current && steps < MAX_CATCH_UP_STEPS
      steps += 1
      candidate = next_step_date(candidate)
    end

    candidate
  end

  def next_step_date(reference_date)
    RecurringScheduledMessages::RecurrenceCalculatorService.new(
      recurrence_rule: @recurring.recurrence_rule,
      last_date: reference_date,
      timezone: series_timezone_name
    ).next_occurrence
  end

  def series_timezone_name
    ScheduledMessages::TimezoneResolver.timezone_name(
      account: @recurring.account,
      inbox: @recurring.inbox,
      timezone: @recurring.timezone
    )
  end

  def series_completed?(next_date)
    return true if next_date.blank?

    rule = @recurring.recurrence_rule.with_indifferent_access
    case rule[:end_type].to_s
    when 'after_count'
      end_count = rule[:end_count].to_i
      end_count.positive? && @recurring.occurrences_sent >= end_count
    when 'on_date'
      end_date = parse_end_date(rule[:end_date])
      end_date.blank? || next_date.in_time_zone(series_timezone_name).to_date > end_date
    else
      false
    end
  end

  def parse_end_date(value)
    return nil if value.blank?

    Date.parse(value.to_s)
  rescue ArgumentError
    nil
  end

  def complete_series!
    @recurring.perform_lifecycle_update!(status: :completed, completed_at: Time.current)
    @previous.perform_lifecycle_update!(next_occurrence_created_at: Time.current)
    create_completion_activity_message
  end

  def create_next_scheduled_message!(next_date)
    next_sm = @recurring.scheduled_messages.build(next_occurrence_attributes(next_date))
    attach_cloned_blob(next_sm)
    next_sm.save!
    @previous.perform_lifecycle_update!(next_occurrence_created_at: Time.current)
    next_sm
  end

  def next_occurrence_attributes(next_date)
    {
      account: @recurring.account,
      inbox: @recurring.inbox,
      conversation: @recurring.conversation,
      author: @recurring.author,
      content: @recurring.content,
      template_params: @recurring.template_params,
      hold_on_reply: @recurring.hold_on_reply,
      timezone: @recurring.timezone,
      scheduled_at: next_date,
      status: :pending
    }
  end

  def attach_cloned_blob(next_sm)
    source = @recurring.attachment.attached? ? @recurring.attachment : @previous.attachment
    return unless source.attached?

    next_sm.attachment.attach(source.blob)
  end

  def create_completion_activity_message
    content = I18n.t(
      'conversations.activity.recurring_scheduled_messages.completed',
      default: 'Recurring scheduled message series completed'
    )
    @recurring.conversation.messages.create!(
      account_id: @recurring.account_id,
      inbox_id: @recurring.inbox_id,
      message_type: :activity,
      content: content
    )
  end
end
