require 'rails_helper'

RSpec.describe Psr::BackfillTrackEnrichmentJob do
  let(:conversation) { create(:conversation, custom_attributes: { 'session_ref_code' => 'ABC' }) }

  before do
    allow(Psr::EnrichRefCodeJob).to receive(:perform_later)
    allow(Ryze::EnrichAdOriginJob).to receive(:perform_later)
  end

  after do
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{conversation.id}") if conversation.persisted?
  end

  def run_backfill
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') { described_class.perform_now }
  end

  it 'enqueues a tracked link and deduplicates repeated runs' do
    conversation
    2.times { run_backfill }
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once.with(conversation.contact_id, conversation.id, 'ABC')
  end

  it 'enqueues a Meta attribution' do
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-1' })
    run_backfill
    expect(Ryze::EnrichAdOriginJob).to have_received(:perform_later)
      .with(conversation.contact_id, conversation.id, { 'ad_id' => 'ad-1', 'ctwa_clid' => nil })
  end

  it 'enqueues both tracked link and Meta attribution' do
    conversation.update!(
      custom_attributes: {
        'session_ref_code' => 'ABC',
        'session_origin_channel' => 'meta_ads',
        'session_ad_id' => 'ad-1'
      }
    )

    run_backfill

    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later)
      .with(conversation.contact_id, conversation.id, 'ABC')
    expect(Ryze::EnrichAdOriginJob).to have_received(:perform_later)
      .with(conversation.contact_id, conversation.id, { 'ad_id' => 'ad-1', 'ctwa_clid' => nil })
  end

  it 'does not create a deduplication key for conversations outside the criteria' do
    conversation.update!(custom_attributes: {})

    run_backfill

    expect(Redis::Alfred.get("PSR_BACKFILL_TOUCH:#{conversation.id}")).to be_nil
  end

  it 'allows retrying after enqueue fails' do
    conversation
    allow(Psr::EnrichRefCodeJob).to receive(:perform_later).and_raise('failed')

    run_backfill
    expect(Redis::Alfred.get("PSR_BACKFILL_TOUCH:#{conversation.id}")).to be_nil

    allow(Psr::EnrichRefCodeJob).to receive(:perform_later)
    run_backfill
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).twice
  end

  it 'skips conversations without a contact' do
    allow(conversation).to receive(:contact_id).and_return(nil)
    described_class.new.send(:enqueue_conversation, conversation)
    expect(Psr::EnrichRefCodeJob).not_to have_received(:perform_later)
  end

  it 'continues after an item fails' do
    broken = create(:conversation, custom_attributes: { 'session_ref_code' => 'BAD' })
    conversation
    allow(Psr::EnrichRefCodeJob).to receive(:perform_later).with(broken.contact_id, broken.id, 'BAD').and_raise('failed')
    run_backfill
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).with(conversation.contact_id, conversation.id, 'ABC')
  ensure
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{broken.id}") if broken
  end

  it 'does nothing when disabled' do
    conversation
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') { described_class.perform_now }
    expect(Psr::EnrichRefCodeJob).not_to have_received(:perform_later)
  end
end
