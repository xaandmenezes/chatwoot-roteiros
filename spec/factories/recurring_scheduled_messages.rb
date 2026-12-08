# frozen_string_literal: true

FactoryBot.define do
  factory :recurring_scheduled_message do
    transient do
      skip_author { false }
    end

    content { 'Recurring scheduled message content' }
    status { :active }
    hold_on_reply { true }
    recurrence_rule { { 'frequency' => 'daily', 'interval' => 1, 'end_type' => 'never' } }

    after(:build) do |recurring, evaluator|
      recurring.account ||= recurring.conversation&.account || recurring.inbox&.account || create(:account)
      recurring.inbox ||= recurring.conversation&.inbox || create(:inbox, account: recurring.account)
      recurring.conversation ||= create(:conversation, account: recurring.account, inbox: recurring.inbox)
      recurring.author ||= create(:user, account: recurring.account) unless evaluator.skip_author
    end

    trait :draft do
      status { :draft }
    end

    trait :completed do
      status { :completed }
      completed_at { Time.current }
    end

    trait :cancelled do
      status { :cancelled }
      cancelled_at { Time.current }
      cancellation_reason { 'customer_replied' }
    end

    trait :weekly do
      recurrence_rule { { 'frequency' => 'weekly', 'interval' => 1, 'week_days' => [1, 3, 5], 'end_type' => 'never' } }
    end

    trait :monthly do
      recurrence_rule { { 'frequency' => 'monthly', 'interval' => 1, 'monthly_type' => 'day_of_month', 'day_of_month' => 15, 'end_type' => 'never' } }
    end

    trait :yearly do
      recurrence_rule { { 'frequency' => 'yearly', 'interval' => 1, 'end_type' => 'never' } }
    end

    trait :without_author do
      skip_author { true }
      author { nil }
    end

    trait :with_attachment do
      after(:build) do |recurring|
        recurring.attachment.attach(
          io: Rails.root.join('spec/assets/avatar.png').open,
          filename: 'avatar.png',
          content_type: 'image/png'
        )
      end
    end
  end
end
