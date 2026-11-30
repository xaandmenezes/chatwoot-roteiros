require 'rails_helper'

RSpec.describe Psr::BackfillTrackEnrichmentJob do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:conversation) { create(:conversation, account: account, custom_attributes: { 'session_ref_code' => 'ABC' }) }

  before do
    allow(Psr::EnrichRefCodeJob).to receive(:perform_later)
    allow(Ryze::EnrichAdOriginJob).to receive(:perform_later)
  end

  after do
    [conversation, other_account].each do |record|
      Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{record.id}") if record&.persisted?
    end
  end

  def run_backfill(account_id: account.id, days: 30, max: 500, since: nil)
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'true') { described_class.perform_now(account_id, days, max, since) }
  end

  it 'enqueues a tracked link and deduplicates repeated runs' do
    conversation
    2.times { run_backfill }
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once.with(conversation.contact_id, conversation.id, 'ABC')
  end

  it 'enqueues a Meta attribution including referral ad_url' do
    conversation.update!(
      custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-1' },
      additional_attributes: { 'referral' => { 'source_url' => 'https://instagram.com/p/ad-1' } }
    )
    run_backfill
    expect(Ryze::EnrichAdOriginJob).to have_received(:perform_later)
      .with(conversation.contact_id, conversation.id, { 'ad_id' => 'ad-1', 'ad_url' => 'https://instagram.com/p/ad-1' })
  end

  it 'skips Meta attribution that has only ctwa_clid without ad_id or ad_url' do
    conversation.update!(custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ctwa_clid' => 'ctwa-only' })
    run_backfill
    expect(Ryze::EnrichAdOriginJob).not_to have_received(:perform_later)
    expect(Redis::Alfred.get("PSR_BACKFILL_TOUCH:#{conversation.id}")).to be_nil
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
      .with(conversation.contact_id, conversation.id, { 'ad_id' => 'ad-1' })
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
    broken = create(:conversation, account: account, custom_attributes: { 'session_ref_code' => 'BAD' })
    conversation
    allow(Psr::EnrichRefCodeJob).to receive(:perform_later).with(broken.contact_id, broken.id, 'BAD').and_raise('failed')
    run_backfill
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).with(conversation.contact_id, conversation.id, 'ABC')
  ensure
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{broken.id}") if broken
  end

  it 'does nothing when disabled' do
    conversation
    with_modified_env(PSR_ATTRIBUTION_ENABLED: 'false') { described_class.perform_now(account.id) }
    expect(Psr::EnrichRefCodeJob).not_to have_received(:perform_later)
  end

  it 'only enqueues conversations of the informed account' do
    conversation
    foreign_conversation = create(:conversation, account: other_account, custom_attributes: { 'session_ref_code' => 'XYZ' })
    run_backfill(account_id: account.id)
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once
                                                                  .with(conversation.contact_id, conversation.id, 'ABC')
    expect(Psr::EnrichRefCodeJob).not_to have_received(:perform_later)
      .with(foreign_conversation.contact_id, foreign_conversation.id, 'XYZ')
  ensure
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{foreign_conversation.id}") if foreign_conversation
  end

  it 'stops at max_conversations and resumes from the logged cursor' do
    first = create(:conversation, account: account, created_at: 3.days.ago, custom_attributes: { 'session_ref_code' => 'AAA' })
    second = create(:conversation, account: account, created_at: 2.days.ago, custom_attributes: { 'session_ref_code' => 'BBB' })
    third = create(:conversation, account: account, created_at: 1.day.ago, custom_attributes: { 'session_ref_code' => 'CCC' })

    allow(Rails.logger).to receive(:info)
    run_backfill(max: 2)

    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).with(first.contact_id, first.id, 'AAA')
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).with(second.contact_id, second.id, 'BBB')
    expect(Psr::EnrichRefCodeJob).not_to have_received(:perform_later).with(third.contact_id, third.id, 'CCC')
    expect(Rails.logger).to have_received(:info).with(/capped=true stopped_at=#{Regexp.escape(second.created_at.iso8601(6))}/)
  ensure
    [first, second, third].each { |record| Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{record.id}") if record }
  end

  it 'continues from the cursor of a previous capped run without re-enqueueing handled conversations' do
    first = create(:conversation, account: account, created_at: 3.days.ago, custom_attributes: { 'session_ref_code' => 'AAA' })
    second = create(:conversation, account: account, created_at: 2.days.ago, custom_attributes: { 'session_ref_code' => 'BBB' })

    run_backfill(max: 1)
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once
                                                                  .with(first.contact_id, first.id, 'AAA')

    run_backfill(max: 500, since: first.created_at.iso8601(6))

    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once
                                                                  .with(second.contact_id, second.id, 'BBB')
    expect(Psr::EnrichRefCodeJob).to have_received(:perform_later).once
                                                                  .with(first.contact_id, first.id, 'AAA')
  ensure
    [first, second].each { |record| Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{record.id}") if record }
  end

  it 'rejects an invalid cursor instead of silently restarting the window' do
    expect { run_backfill(since: 'not-a-timestamp') }.to raise_error(ArgumentError, /Cursor inválido/)
  end
end
