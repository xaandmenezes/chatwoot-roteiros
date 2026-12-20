require 'rails_helper'

RSpec.describe Psr::StructuredAttributionService do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }

  it 'creates structured attribution and derives readable labels and click_to_message_seconds' do
    clicked_at = Time.zone.parse('2026-11-30 10:00:00 UTC')
    message_at = Time.zone.parse('2026-11-30 10:01:15 UTC')

    result = described_class.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: {
        origin_channel: 'tracked_link',
        ref_code: 'ABCD12',
        route_name: 'Caraíva',
        utm_source: 'instagram',
        utm_medium: 'cpc',
        utm_campaign: 'lal_views_reels',
        utm_content: 'lal_car',
        passeio: 'Caraíva',
        clicked_at: clicked_at,
        message_at: message_at,
        sticky_hit: true
      }
    )

    expect(result.status).to eq(:attributed)
    record = result.attribution
    expect(record.confidence).to eq(99)
    expect(record.origin_label).to eq('Meta Ads')
    expect(record.campaign_label).to eq('Lookalike Views Reels')
    expect(record.content_label).to eq('[LAL] Caraíva Normal x Balsa')
    expect(record.click_to_message_seconds).to eq(75)
    expect(record.sticky_hit).to be(true)
  end

  it 'prevents lower-confidence layers from overwriting higher-confidence attribution across all 5 tiers' do
    described_class.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: { origin_channel: 'tracked_link', ref_code: 'WIN99', utm_source: 'google', utm_medium: 'cpc' }
    )

    %w[ad_payload attribution_rule temporal_window tag_map].each do |lower_method|
      result = described_class.call(
        conversation: conversation,
        resolution_method: lower_method,
        attributes: { origin_channel: 'meta_ads', utm_source: 'meta', ad_id: 'ad-overwrite' }
      )

      expect(result.status).to eq(:preserved)
      expect(result.reason).to eq(:higher_confidence_exists)
      expect(conversation.reload.psr_conversation_attribution.resolution_method).to eq('ref_code')
      expect(conversation.psr_conversation_attribution.ref_code).to eq('WIN99')
    end
  end

  it 'prevents equal-confidence overwrites by default' do
    described_class.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-1', message_at: '2026-11-30T10:00:00Z' }
    )

    blocked = described_class.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-2' }
    )
    expect(blocked.status).to eq(:preserved)
    expect(blocked.reason).to eq(:equal_confidence_preserved)
    expect(conversation.reload.psr_conversation_attribution.ad_id).to eq('ad-1')
  end

  it 'allows equal-confidence enrichment when allow_same_tier_update is true' do
    described_class.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-1', message_at: '2026-11-30T10:00:00Z' }
    )

    updated = described_class.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      allow_same_tier_update: true,
      attributes: { utm_campaign: 'captacao_rj', utm_content: 'rj_car', passeio: 'Caraíva', evidence: { 'enriched' => true } }
    )
    expect(updated.status).to eq(:updated)
    expect(updated.attribution.ad_id).to eq('ad-1')
    expect(updated.attribution.message_at).to be_present
    expect(updated.attribution.campaign_label).to eq('Captação RJ')
    expect(updated.attribution.content_label).to eq('[RJ] Caraíva Normal x Balsa')
  end

  it 'upgrades lower-confidence tiers cleanly and clears stale lower-tier fields' do
    described_class.call(
      conversation: conversation,
      resolution_method: 'tag_map',
      attributes: { origin_channel: 'site', origin_label: 'Site', travel_month: '2026-12' }
    )
    described_class.call(
      conversation: conversation,
      resolution_method: 'attribution_rule',
      attributes: { origin_channel: 'meta_ads', utm_source: 'meta', utm_medium: 'cpc', utm_campaign: 'captacao_sp' }
    )
    described_class.call(
      conversation: conversation,
      resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-95', ctwa_clid: 'ctwa-95' }
    )
    upgraded = described_class.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: { origin_channel: 'tracked_link', ref_code: 'REF99', route_name: 'Ilha Grande' }
    )

    expect(upgraded.status).to eq(:upgraded)
    record = conversation.reload.psr_conversation_attribution
    expect(record.resolution_method).to eq('ref_code')
    expect(record.confidence).to eq(99)
    expect(record.ref_code).to eq('REF99')
    expect(record.ad_id).to be_nil
    expect(record.ctwa_clid).to be_nil
    expect(record.travel_month).to eq('2026-12')
  end

  it 'ignores negative click_to_message_seconds and rescues ActiveRecord::RecordNotUnique' do
    result = described_class.call(
      conversation: conversation,
      resolution_method: 'ref_code',
      attributes: {
        origin_channel: 'tracked_link',
        ref_code: 'CLK01',
        clicked_at: '2026-11-30T10:05:00Z',
        message_at: '2026-11-30T10:00:00Z'
      }
    )
    expect(result.attribution.click_to_message_seconds).to be_nil

    existing = result.attribution
    conversation.reload
    allow(conversation).to receive(:with_lock).and_raise(ActiveRecord::RecordNotUnique, 'duplicate')
    rescued = described_class.call(conversation: conversation, resolution_method: 'ad_payload')
    expect(rescued.status).to eq(:preserved)
    expect(rescued.reason).to eq(:concurrent_attribution_recorded)
    expect(rescued.attribution).to eq(existing)
  end

  it 'invokes on_mutated inside the transaction with lock-fresh pre-state and skips it when preserved' do
    events = []
    callback = ->(conversation:, previous_attributes:) { events << [conversation.id, previous_attributes&.dig('resolution_method')] }

    described_class.call(
      conversation: conversation, resolution_method: 'tag_map',
      attributes: { origin_channel: 'site', origin_label: 'Site' }, on_mutated: callback
    )
    described_class.call(
      conversation: conversation, resolution_method: 'tag_map',
      attributes: { origin_channel: 'other', origin_label: 'Outro' }, on_mutated: callback
    )
    described_class.call(
      conversation: conversation, resolution_method: 'ad_payload',
      attributes: { origin_channel: 'meta_ads', ad_id: 'ad-1' }, on_mutated: callback
    )

    expect(events).to eq([[conversation.id, nil], [conversation.id, 'tag_map']])

    expect do
      described_class.call(
        conversation: conversation, resolution_method: 'ref_code',
        attributes: { origin_channel: 'tracked_link', ref_code: 'FAIL1' },
        on_mutated: ->(**) { raise IOError, 'disk full' }
      )
    end.to raise_error(IOError, 'disk full')

    expect(conversation.reload.psr_conversation_attribution.resolution_method).to eq('ad_payload')
  end
end
