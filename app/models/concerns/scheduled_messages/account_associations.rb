module ScheduledMessages::AccountAssociations
  extend ActiveSupport::Concern

  included do
    has_many :recurring_scheduled_messages, dependent: :destroy_async
    has_many :scheduled_messages, dependent: :destroy_async
  end
end
