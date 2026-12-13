require 'rails_helper'

RSpec.describe Psr::Recap::TriggerService do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }

  after do
    described_class.release_inflight!(conversation.id)
    Redis::Alfred.delete(described_class.daily_account_key(account.id))
  end

  describe '.enqueue_if_eligible!' do
    let(:eligibility_double) { instance_double(Psr::Recap::EligibilityService) }

    before do
      allow(Psr::Recap::EligibilityService).to receive(:new).with(conversation).and_return(eligibility_double)
    end

    it 'does not enqueue or create a recap when conversation is ineligible' do
      allow(eligibility_double).to receive(:evaluate).and_return(eligible: false, reason: :below_depth)

      result = nil
      expect do
        result = described_class.enqueue_if_eligible!(conversation)
      end.not_to have_enqueued_job(Psr::ConversationRecapJob)

      expect(result).to include(enqueued: false, recap: nil, eligibility: { eligible: false, reason: :below_depth })
      expect(Psr::ConversationRecap.find_by(conversation_id: conversation.id)).to be_nil
    end

    it 'marks recap updating, sets inflight lock, enqueues job on :low, and deduplicates concurrent calls' do
      allow(eligibility_double).to receive(:evaluate).and_return(eligible: true, mode: :full, reason: nil)

      first_result = nil
      second_result = nil
      expect do
        first_result = described_class.enqueue_if_eligible!(conversation)
        second_result = described_class.enqueue_if_eligible!(conversation)
      end.to have_enqueued_job(Psr::ConversationRecapJob).with(conversation.id, force: false).on_queue('low').exactly(:once)

      expect(first_result[:enqueued]).to be(true)
      expect(first_result[:recap].status).to eq('updating')
      expect(Redis::Alfred.get(described_class.inflight_key(conversation.id))).to eq('1')
      expect(second_result[:enqueued]).to be(false)
      expect(second_result[:eligibility]).to eq(eligible: false, reason: :already_updating)
    end
  end

  describe '.enqueue_manual_refresh!' do
    let(:settings_double) { instance_double(Psr::Ai::Settings, feature_configured_fast?: true) }

    before do
      allow(Psr::Ai::Settings).to receive(:new).with(account).and_return(settings_double)
    end

    it 'raises NotConfiguredError when recap feature is not configured' do
      allow(settings_double).to receive(:feature_configured_fast?).with('recap').and_return(false)

      expect { described_class.enqueue_manual_refresh!(conversation) }.to raise_error(Psr::Ai::Client::NotConfiguredError)
    end

    it 'marks recap updating and enqueues a forced job on :low' do
      result = nil
      expect do
        result = described_class.enqueue_manual_refresh!(conversation)
      end.to have_enqueued_job(Psr::ConversationRecapJob).with(conversation.id, force: true).on_queue('low').exactly(:once)

      expect(result[:enqueued]).to be(true)
      expect(result[:recap].status).to eq('updating')
    end
  end

  describe 'account daily quota counter' do
    it 'claims atomically up to limit with 48h TTL, rejects above limit, and refunds cleanly' do
      expect(described_class.claim_account_daily_quota!(account, limit: 2)).to be(true)
      expect(described_class.claim_account_daily_quota!(account, limit: 2)).to be(true)
      expect(described_class.claim_account_daily_quota!(account, limit: 2)).to be(false)
      expect(described_class.account_daily_count(account)).to eq(2)
      expect(Redis::Alfred.ttl(described_class.daily_account_key(account.id))).to be_between(1, 48.hours.to_i)

      described_class.refund_account_daily_quota!(account)
      expect(described_class.account_daily_count(account)).to eq(1)
    end
  end
end
