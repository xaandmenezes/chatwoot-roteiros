class AutoAssignment::MorningBatchAssignmentJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(inbox_id: nil)
    return unless enabled?

    target_inboxes(inbox_id).find_each do |inbox|
      AutoAssignment::MorningBatchAssignmentService.new(inbox: inbox).perform
    end
  end

  private

  def enabled?
    ENV.fetch('PSR_MORNING_DISTRIBUTION_ENABLED', 'true').to_s.downcase != 'false'
  end

  def target_inboxes(explicit_inbox_id)
    return Inbox.where(id: explicit_inbox_id, enable_auto_assignment: true) if explicit_inbox_id.present?

    pilot_id = AutoAssignment::PilotAssignmentService.inbox_id
    return Inbox.where(id: pilot_id, enable_auto_assignment: true) if pilot_id.present?

    Inbox.where(enable_auto_assignment: true)
  end
end
