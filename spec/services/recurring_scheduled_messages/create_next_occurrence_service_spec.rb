require 'rails_helper'

RSpec.describe RecurringScheduledMessages::CreateNextOccurrenceService do
  let(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let(:conversation) { create(:conversation, account: account) }
  let(:user) { create(:user, account: account) }

  it 'creates the next occurrence preserving attributes and cloning attachment blob' do
    recurring = create(
      :recurring_scheduled_message,
      :with_attachment,
      account: account,
      inbox: conversation.inbox,
      conversation: conversation,
      author: user,
      content: 'Follow up',
      hold_on_reply: false,
      recurrence_rule: { 'frequency' => 'daily', 'interval' => 1, 'end_type' => 'never' }
    )
    previous = create(
      :scheduled_message,
      :sent,
      conversation: conversation,
      author: user,
      recurring_scheduled_message: recurring,
      content: 'Follow up',
      hold_on_reply: false,
      scheduled_at: 1.hour.from_now
    )

    next_sm = described_class.new(recurring_scheduled_message: recurring, previous_scheduled_message: previous).perform

    expect(next_sm).to be_persisted
    expect(next_sm).to have_attributes(status: 'pending', hold_on_reply: false, timezone: 'America/Sao_Paulo')
    expect(next_sm.attachment).to be_attached
    expect(next_sm.attachment.blob_id).to eq(recurring.attachment.blob_id)
    expect(recurring.reload.occurrences_sent).to eq(1)
    expect(previous.reload.next_occurrence_created_at).to be_present
  end

  it 'guarantees idempotency and skips duplicate creation when already generated' do
    recurring = create(:recurring_scheduled_message, conversation: conversation, author: user)
    previous = create(
      :scheduled_message,
      :sent,
      conversation: conversation,
      author: user,
      recurring_scheduled_message: recurring,
      scheduled_at: 1.hour.from_now
    )

    first = described_class.new(recurring_scheduled_message: recurring, previous_scheduled_message: previous).perform
    second = described_class.new(recurring_scheduled_message: recurring, previous_scheduled_message: previous).perform

    expect(first).to be_present
    expect(second).to be_nil
    expect(recurring.scheduled_messages.pending.count).to eq(1)
    expect(recurring.reload.occurrences_sent).to eq(1)
  end

  it 'completes the series and creates an activity message when after_count is reached' do
    recurring = create(
      :recurring_scheduled_message,
      conversation: conversation,
      author: user,
      occurrences_sent: 1,
      recurrence_rule: { 'frequency' => 'daily', 'interval' => 1, 'end_type' => 'after_count', 'end_count' => 2 }
    )
    previous = create(
      :scheduled_message,
      :sent,
      conversation: conversation,
      author: user,
      recurring_scheduled_message: recurring,
      scheduled_at: 1.hour.from_now
    )

    result = described_class.new(recurring_scheduled_message: recurring, previous_scheduled_message: previous).perform

    expect(result).to be_nil
    expect(recurring.reload.status).to eq('completed')
    expect(recurring.completed_at).to be_present
    expect(recurring.occurrences_sent).to eq(2)
    expect(conversation.messages.activity.count).to eq(1)
  end

  it 'completes the series when next date exceeds on_date in the series timezone' do
    travel_to(Time.utc(2026, 12, 3, 12, 0, 0)) do
      recurring = create(
        :recurring_scheduled_message,
        account: account,
        conversation: conversation,
        author: user,
        recurrence_rule: { 'frequency' => 'daily', 'interval' => 1, 'end_type' => 'on_date', 'end_date' => '2026-12-03' }
      )
      previous = create(
        :scheduled_message,
        :sent,
        account: account,
        conversation: conversation,
        author: user,
        recurring_scheduled_message: recurring,
        scheduled_at: Time.utc(2026, 12, 3, 20, 0, 0) # 17:00 America/Sao_Paulo on 2026-12-03
      )

      result = described_class.new(recurring_scheduled_message: recurring, previous_scheduled_message: previous).perform

      expect(result).to be_nil
      expect(recurring.reload.status).to eq('completed')
    end
  end

  it 'does not increment occurrences_sent when skip_increment is true' do
    recurring = create(
      :recurring_scheduled_message,
      conversation: conversation,
      author: user,
      recurrence_rule: { 'frequency' => 'daily', 'interval' => 1, 'end_type' => 'after_count', 'end_count' => 1 }
    )
    previous = create(
      :scheduled_message,
      :failed,
      conversation: conversation,
      author: user,
      recurring_scheduled_message: recurring,
      scheduled_at: 1.hour.from_now
    )

    next_sm = described_class.new(
      recurring_scheduled_message: recurring,
      previous_scheduled_message: previous,
      skip_increment: true
    ).perform

    expect(next_sm).to be_persisted
    expect(recurring.reload.occurrences_sent).to eq(0)
    expect(recurring.status).to eq('active')
  end
end
