class RecurringScheduledMessages::OccurrenceSyncService
  def initialize(recurring_scheduled_message)
    @recurring = recurring_scheduled_message
  end

  def create_initial!(scheduled_at)
    occurrence = build_occurrence(scheduled_at)
    occurrence.save!
    occurrence
  end

  def sync_pending!(scheduled_at_state:, scheduled_at:, remove_attachment: false)
    pending_sm = @recurring.scheduled_messages.pending.order(scheduled_at: :asc, id: :asc).first
    if pending_sm.present?
      update_pending!(pending_sm, scheduled_at_state: scheduled_at_state, scheduled_at: scheduled_at, remove_attachment: remove_attachment)
    elsif can_seed_initial?(scheduled_at)
      { occurrence: create_initial!(scheduled_at), occurrence_event: Events::Types::SCHEDULED_MESSAGE_CREATED, enqueue: true }
    else
      { occurrence: nil, occurrence_event: nil, enqueue: false }
    end
  end

  def cancel!(reason: nil)
    cancelled = []
    cannot_cancel = false
    @recurring.with_lock do
      unless @recurring.active?
        cannot_cancel = true
        next
      end

      @recurring.perform_lifecycle_update!(status: :cancelled, cancelled_at: Time.current, cancellation_reason: reason)
      cancelled = cancel_pending_occurrences!(reason: reason)
    end
    [cancelled, cannot_cancel]
  end

  def cancel_pending_occurrences!(reason: nil)
    cancelled = []
    @recurring.scheduled_messages.where(status: [:pending, :held]).find_each do |child|
      child.with_lock do
        next unless child.pending? || child.held?

        child.perform_lifecycle_update!(status: :cancelled, cancelled_at: Time.current, status_reason: reason)
        cancelled << child
      end
    end
    cancelled
  end

  private

  def can_seed_initial?(scheduled_at)
    @recurring.active? &&
      scheduled_at.present? &&
      !@recurring.scheduled_messages.exists?(status: [:pending, :processing])
  end

  def update_pending!(pending_sm, scheduled_at_state:, scheduled_at:, remove_attachment:)
    pending_sm.with_lock do
      next { occurrence: nil, occurrence_event: nil, enqueue: false } unless pending_sm.pending?

      previous_scheduled_at = pending_sm.scheduled_at
      pending_sm.assign_attributes(sync_attributes(scheduled_at_state, scheduled_at))
      sync_attachment(pending_sm, remove_attachment: remove_attachment)
      pending_sm.save!

      {
        occurrence: pending_sm,
        occurrence_event: Events::Types::SCHEDULED_MESSAGE_UPDATED,
        enqueue: pending_sm.scheduled_at != previous_scheduled_at
      }
    end
  end

  def build_occurrence(scheduled_at)
    occurrence = @recurring.scheduled_messages.build(
      account: @recurring.account,
      inbox: @recurring.inbox,
      conversation: @recurring.conversation,
      author: @recurring.author,
      content: @recurring.content,
      template_params: @recurring.template_params,
      hold_on_reply: @recurring.hold_on_reply,
      timezone: @recurring.timezone,
      scheduled_at: scheduled_at,
      status: :pending
    )
    occurrence.attachment.attach(@recurring.attachment.blob) if @recurring.attachment.attached?
    occurrence
  end

  def sync_attributes(scheduled_at_state, scheduled_at)
    attrs = {
      content: @recurring.content,
      template_params: @recurring.template_params,
      hold_on_reply: @recurring.hold_on_reply,
      timezone: @recurring.timezone
    }
    attrs[:scheduled_at] = scheduled_at if scheduled_at_state == :ok && scheduled_at.present?
    attrs
  end

  def sync_attachment(pending_sm, remove_attachment:)
    if @recurring.attachment.attached?
      return if pending_sm.attachment.attached? && pending_sm.attachment.blob_id == @recurring.attachment.blob_id

      pending_sm.attachment = @recurring.attachment.blob
    elsif remove_attachment && pending_sm.attachment.attached?
      pending_sm.attachment.detach
    end
  end
end
