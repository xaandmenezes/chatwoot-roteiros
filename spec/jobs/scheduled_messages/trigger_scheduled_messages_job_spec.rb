require 'rails_helper'

RSpec.describe ScheduledMessages::TriggerScheduledMessagesJob do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }
  let(:user) { create(:user, account: account) }

  it 'enqueues due scheduled messages and recovers stuck processing records' do
    due_sm = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 1.minute.from_now)
    future_sm = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 2.hours.from_now)
    stuck_sm = create(:scheduled_message, :processing, conversation: conversation, author: user,
                                                       scheduled_at: 10.minutes.ago, processing_started_at: 6.minutes.ago)
    recent_processing_sm = create(
      :scheduled_message,
      :processing,
      conversation: conversation,
      author: user,
      scheduled_at: 1.minute.ago,
      processing_started_at: 3.minutes.from_now
    )

    travel_to(5.minutes.from_now) do
      expect do
        described_class.perform_now
      end.to have_enqueued_job(ScheduledMessages::SendScheduledMessageJob).with(due_sm.id)
         .and have_enqueued_job(ScheduledMessages::SendScheduledMessageJob).with(stuck_sm.id)

      expect(ScheduledMessages::SendScheduledMessageJob).not_to have_been_enqueued.with(future_sm.id)
      expect(ScheduledMessages::SendScheduledMessageJob).not_to have_been_enqueued.with(recent_processing_sm.id)
      expect(stuck_sm.reload.status).to eq('pending')
    end
  end
end
