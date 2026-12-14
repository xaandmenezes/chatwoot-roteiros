require 'rails_helper'

RSpec.describe Psr::ConversationRecap do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  describe 'validations and associations' do
    it 'syncs account_id from conversation and applies safe defaults' do
      recap = described_class.create!(conversation: conversation)

      expect(recap.account_id).to eq(account.id)
      expect(recap.status).to eq('idle')
      expect(recap.incremental_updates_count).to eq(0)
      expect(recap.daily_updates_count).to eq(0)
      expect(conversation.reload.psr_conversation_recap).to eq(recap)
    end

    it 'enforces uniqueness per conversation, valid statuses, and same-account ownership' do
      described_class.create!(conversation: conversation)

      duplicate = described_class.new(conversation: conversation)
      expect(duplicate).not_to be_valid
      expect(duplicate.errors[:conversation_id]).to be_present

      other_account = create(:account)
      cross_account = described_class.new(account: other_account, conversation: conversation, status: 'bogus')
      expect(cross_account).not_to be_valid
      expect(cross_account.errors[:status]).to be_present
      expect(cross_account.errors[:conversation_id]).to include('must belong to the same account')
    end
  end

  describe 'state helpers' do
    it 'detects active vs stale updating state and daily update count by date' do
      recap = described_class.create!(
        conversation: conversation,
        status: 'updating',
        daily_updates_date: Date.current,
        daily_updates_count: 3
      )

      expect(recap.updating?).to be(true)
      expect(recap.actively_updating?).to be(true)
      expect(recap.daily_updates_for(Date.current)).to eq(3)
      expect(recap.daily_updates_for(Date.current + 1.day)).to eq(0)

      travel_to(3.minutes.from_now) do
        expect(recap.actively_updating?).to be(false)
      end
    end
  end
end
