require 'rails_helper'

RSpec.describe Psr::BackfillStructuredAttributionsJob do
  let(:account) { create(:account) }
  let(:channel_api) { create(:channel_api, account: account) }
  let(:inbox) { channel_api.reload.inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }

  it 'uses the :low queue' do
    expect(described_class.new.queue_name).to eq('low')
  end

  it 'does nothing when PSR_ATTRIBUTION_ENABLED is not true' do
    conversation.update_labels(['google-ads'])

    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') do
      expect(described_class.perform_now(account.id, { dry_run: false })).to be_nil
    end

    expect(conversation.reload.psr_conversation_attribution).to be_nil
  end

  it 'runs the backfill runner and logs structured summary lines when enabled' do
    conversation.update_labels(['google-ads'])
    allow(Rails.logger).to receive(:info)

    result = with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') do
      described_class.perform_now(account.id, { dry_run: false, enrich_remote: false, days_back: 7 })
    end

    expect(result.created).to eq(1)
    expect(conversation.reload.psr_conversation_attribution.resolution_method).to eq('tag_map')
    expect(Rails.logger).to have_received(:info).with(/\[APPLIED\] psr:backfill_attributions account_id=#{account.id}/)
  end
end
