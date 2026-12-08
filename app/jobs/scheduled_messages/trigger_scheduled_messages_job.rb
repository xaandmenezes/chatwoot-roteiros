class ScheduledMessages::TriggerScheduledMessagesJob < ApplicationJob
  queue_as :scheduled_jobs

  STUCK_PROCESSING_THRESHOLD = 5.minutes
  BATCH_SIZE = 100

  def perform
    enqueue_due_messages
    recover_stuck_processing_messages
  end

  private

  def enqueue_due_messages
    ScheduledMessage.due_for_sending.find_each(batch_size: BATCH_SIZE) do |scheduled_message|
      ScheduledMessages::SendScheduledMessageJob.perform_later(scheduled_message.id)
    end
  end

  def recover_stuck_processing_messages
    cutoff = STUCK_PROCESSING_THRESHOLD.ago
    ScheduledMessage.stuck_in_processing(cutoff).find_each(batch_size: BATCH_SIZE) do |scheduled_message|
      recover_stuck_message(scheduled_message, cutoff)
    end
  end

  def recover_stuck_message(scheduled_message, cutoff)
    recovered = false
    scheduled_message.with_lock do
      next unless scheduled_message.processing? && scheduled_message.message_id.nil?
      next unless scheduled_message.processing_started_at.nil? || scheduled_message.processing_started_at < cutoff

      scheduled_message.perform_lifecycle_update!(skip_future_validation: true, status: :pending, processing_started_at: nil)
      recovered = true
    end

    ScheduledMessages::SendScheduledMessageJob.perform_later(scheduled_message.id) if recovered
  end
end
