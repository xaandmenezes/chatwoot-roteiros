# frozen_string_literal: true

FactoryBot.define do
  factory :scheduled_message do
    transient do
      skip_author { false }
    end

    content { 'Scheduled message content' }
    status { :pending }
    scheduled_at { 1.hour.from_now }
    hold_on_reply { true }

    after(:build) do |scheduled_message, evaluator|
      scheduled_message.account ||= scheduled_message.conversation&.account || scheduled_message.inbox&.account || create(:account)
      scheduled_message.inbox ||= scheduled_message.conversation&.inbox || create(:inbox, account: scheduled_message.account)
      scheduled_message.conversation ||= create(:conversation, account: scheduled_message.account, inbox: scheduled_message.inbox)
      scheduled_message.author ||= create(:user, account: scheduled_message.account) unless evaluator.skip_author
    end

    trait :draft do
      status { :draft }
      scheduled_at { nil }
    end

    trait :processing do
      status { :processing }
      processing_started_at { Time.current }
      attempts_count { 1 }
    end

    trait :sent do
      status { :sent }
      sent_at { Time.current }
      attempts_count { 1 }
    end

    trait :failed do
      status { :failed }
      failed_at { Time.current }
      failure_reason { 'Delivery failed' }
      attempts_count { 1 }
    end

    trait :held do
      status { :held }
      held_at { Time.current }
      status_reason { 'customer_replied' }
    end

    trait :cancelled do
      status { :cancelled }
      cancelled_at { Time.current }
    end

    trait :without_author do
      skip_author { true }
      author { nil }
    end

    trait :with_attachment do
      after(:build) do |scheduled_message|
        scheduled_message.attachment.attach(
          io: Rails.root.join('spec/assets/avatar.png').open,
          filename: 'avatar.png',
          content_type: 'image/png'
        )
      end
    end
  end
end
