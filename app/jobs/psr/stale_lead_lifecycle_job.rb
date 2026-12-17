class Psr::StaleLeadLifecycleJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform(account_id: nil)
    return unless Psr::StaleLeadLifecycleService.enabled?

    scope = account_id.present? ? Account.where(id: account_id) : Account.all
    scope.find_each do |account|
      Psr::StaleLeadLifecycleService.new(account: account).perform
    end
  end
end
