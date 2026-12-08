class ScheduledMessages::SendScheduledMessageJob < ApplicationJob
  queue_as :medium

  def perform(scheduled_message_id)
    scheduled_message = ScheduledMessage.find_by(id: scheduled_message_id)
    return if scheduled_message.blank?

    ScheduledMessages::DispatchService.new(scheduled_message).perform
  end
end
