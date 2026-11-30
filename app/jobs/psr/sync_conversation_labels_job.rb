class Psr::SyncConversationLabelsJob < ApplicationJob
  queue_as :default

  def perform(conversation_id, occurred_at = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation && !Psr::MessageEligibility.group_conversation?(conversation)

    sync_time = parse_occurred_at(occurred_at) || Time.current
    Psr::StageTransitionRecorder.sync_labels(
      conversation: conversation,
      current_labels: conversation.label_list,
      occurred_at: sync_time
    )
    Psr::LabelMetadataSyncService.call(conversation: conversation)
  end

  private

  def parse_occurred_at(value)
    return nil if value.blank?
    return value.in_time_zone if value.respond_to?(:in_time_zone)

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end
end
