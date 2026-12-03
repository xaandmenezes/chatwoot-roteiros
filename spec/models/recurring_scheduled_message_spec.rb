require 'rails_helper'

RSpec.describe RecurringScheduledMessage do
  let(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let(:conversation) { create(:conversation, account: account) }
  let(:user) { create(:user, account: account) }

  describe 'validations' do
    it 'validates recurrence_rule frequency, interval, week_days, and end conditions' do
      invalid_freq = build(:recurring_scheduled_message, conversation: conversation, author: user, recurrence_rule: { 'frequency' => 'hourly' })
      invalid_interval = build(:recurring_scheduled_message, conversation: conversation, author: user,
                                                             recurrence_rule: { 'frequency' => 'daily', 'interval' => 0 })
      invalid_days = build(:recurring_scheduled_message, conversation: conversation, author: user,
                                                         recurrence_rule: { 'frequency' => 'weekly', 'week_days' => [7] })
      invalid_end = build(:recurring_scheduled_message, conversation: conversation, author: user,
                                                        recurrence_rule: { 'frequency' => 'daily', 'end_type' => 'after_count', 'end_count' => 0 })

      expect(invalid_freq).not_to be_valid
      expect(invalid_interval).not_to be_valid
      expect(invalid_days).not_to be_valid
      expect(invalid_end).not_to be_valid
    end

    it 'validates template_params via TemplateContractValidator' do
      api_channel = create(:channel_api, account: account)
      api_conv = create(:conversation, account: account, inbox: api_channel.inbox)
      recurring = build(
        :recurring_scheduled_message,
        conversation: api_conv,
        author: user,
        template_params: { 'name' => 'promo', 'language' => 'pt_BR' }
      )

      expect(recurring).not_to be_valid
      expect(recurring.errors[:template_params]).to be_present
    end

    it 'prevents edits on completed or cancelled series' do
      completed = create(:recurring_scheduled_message, :completed, conversation: conversation, author: user)
      cancelled = create(:recurring_scheduled_message, :cancelled, conversation: conversation, author: user)

      expect(completed.update(content: 'Changed')).to be(false)
      expect(cancelled.update(content: 'Changed')).to be(false)
    end
  end

  describe '#push_event_data' do
    it 'includes pending_scheduled_message, scheduled_messages, recurrence_description, and metadata' do
      recurring = create(:recurring_scheduled_message, :weekly, conversation: conversation, author: user)
      pending_sm = create(:scheduled_message, conversation: conversation, author: user, recurring_scheduled_message: recurring)

      data = recurring.push_event_data

      expect(data).to include(
        id: recurring.id,
        status: 'active',
        conversation_id: conversation.display_id,
        timezone: 'America/Sao_Paulo',
        hold_on_reply: true,
        occurrences_sent: 0
      )
      expect(data[:recurrence_description]).to be_present
      expect(data[:pending_scheduled_message][:id]).to eq(pending_sm.id)
      expect(data[:scheduled_messages].map { |item| item[:id] }).to eq([pending_sm.id])
    end
  end
end
