require 'rails_helper'

RSpec.describe ScheduledMessage do
  let(:account) { create(:account, reporting_timezone: 'America/Sao_Paulo') }
  let(:inbox) { create(:inbox, account: account) }
  let(:contact) { create(:contact, account: account, name: 'Maria Silva', email: 'maria@example.com') }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:user) { create(:user, account: account) }

  describe 'validations and callbacks' do
    it 'assigns account timezone automatically when timezone is not explicitly provided' do
      sm = create(:scheduled_message, account: account, inbox: inbox, conversation: conversation, author: user)

      expect(sm.timezone).to eq('America/Sao_Paulo')
    end

    it 'renders Liquid variables while preserving inline code blocks' do
      sm = create(
        :scheduled_message,
        conversation: conversation,
        author: user,
        content: 'Hello {{contact.first_name}}, keep `{{contact.email}}` intact'
      )

      expect(sm.content).to eq('Hello Maria, keep `{{contact.email}}` intact')
    end

    it 'allows draft without scheduled_at and requires scheduled_at in the future for pending' do
      draft = build(:scheduled_message, :draft, conversation: conversation, author: user)
      past_pending = build(:scheduled_message, conversation: conversation, author: user, scheduled_at: 10.minutes.ago)

      expect(draft).to be_valid
      expect(past_pending).not_to be_valid
      expect(past_pending.errors[:scheduled_at]).to be_present
    end

    it 'requires content unless template_params or attachment is present' do
      empty_sm = build(:scheduled_message, conversation: conversation, author: user, content: nil)
      attached_sm = build(:scheduled_message, :with_attachment, conversation: conversation, author: user, content: nil)

      expect(empty_sm).not_to be_valid
      expect(attached_sm).to be_valid
    end

    it 'validates conversation belongs to the same account and inbox' do
      other_account = create(:account)
      other_inbox = create(:inbox, account: account)

      mismatch_account = build(:scheduled_message, account: other_account, inbox: inbox, conversation: conversation, author: user)
      mismatch_inbox = build(:scheduled_message, account: account, inbox: other_inbox, conversation: conversation, author: user)

      expect(mismatch_account).not_to be_valid
      expect(mismatch_inbox).not_to be_valid
    end

    it 'restricts user updates to draft, pending, and held statuses' do
      pending_sm = create(:scheduled_message, conversation: conversation, author: user)
      sent_sm = create(:scheduled_message, :sent, conversation: conversation, author: user)
      cancelled_sm = create(:scheduled_message, :cancelled, conversation: conversation, author: user)

      expect(pending_sm.update(content: 'Updated text')).to be(true)
      expect(sent_sm.update(content: 'Tampered')).to be(false)
      expect(cancelled_sm.update(status: :pending)).to be(false)
    end
  end

  describe 'scopes and serialization' do
    it 'returns due_for_sending only for pending messages at or before now on open or pending conversations' do
      due_open = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 1.minute.from_now)
      future_sm = create(:scheduled_message, conversation: conversation, author: user, scheduled_at: 2.hours.from_now)
      resolved_conv = create(:conversation, account: account, inbox: inbox, status: :resolved)
      due_resolved = create(:scheduled_message, conversation: resolved_conv, author: user, scheduled_at: 1.minute.from_now)

      travel_to(5.minutes.from_now) do
        expect(described_class.due_for_sending).to include(due_open)
        expect(described_class.due_for_sending).not_to include(future_sm, due_resolved)
      end
    end

    it 'serializes the full push_event_data JSON contract' do
      sm = create(:scheduled_message, :with_attachment, conversation: conversation, author: user, scheduled_at: Time.utc(2026, 12, 10, 15, 0, 0))
      data = sm.push_event_data

      expect(data).to include(
        id: sm.id,
        content: sm.content,
        inbox_id: inbox.id,
        conversation_id: conversation.display_id,
        account_id: account.id,
        status: 'pending',
        timezone: 'America/Sao_Paulo'
      )
      expect(data[:scheduled_at]).to eq(sm.scheduled_at.to_i)
      expect(data[:scheduled_at_iso]).to eq('2026-12-10T12:00:00-03:00')
      expect(data[:author][:id]).to eq(user.id)
      expect(data[:attachment][:filename]).to eq('avatar.png')
    end
  end
end
