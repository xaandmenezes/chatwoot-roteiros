class Psr::DispatchDueSalesTaskNotificationsJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Psr::SalesTaskNotificationDispatcher.dispatch_due!
  end
end
