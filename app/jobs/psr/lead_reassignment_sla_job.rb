class Psr::LeadReassignmentSlaJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(inbox_id: nil)
    return unless Psr::LeadReassignmentSlaService.enabled?
    return unless Psr::BusinessHours.in_window?

    target_inboxes(inbox_id).find_each do |inbox|
      Psr::LeadReassignmentSlaService.new(inbox: inbox).perform
    end
  end

  private

  def target_inboxes(explicit_inbox_id)
    return Inbox.where(id: explicit_inbox_id, enable_auto_assignment: true) if explicit_inbox_id.present?

    pilot_id = AutoAssignment::PilotAssignmentService.inbox_id
    return Inbox.where(id: pilot_id, enable_auto_assignment: true) if pilot_id.present?

    Inbox.where(enable_auto_assignment: true)
  end
end
