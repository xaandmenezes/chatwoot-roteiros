require 'rails_helper'

RSpec.describe Psr::ConversationAttributionPresenter do
  let(:account) { create(:account) }
  let(:conversation) { create(:conversation, account: account) }

  it 'includes psr_stage_transitions chronologically as stage_transition journey steps' do
    t1 = Time.zone.parse('2026-11-30 10:00:00 UTC')
    t2 = Time.zone.parse('2026-11-30 11:00:00 UTC')

    Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'tag_map',
      attributes: { origin_channel: 'instagram', origin_label: 'Instagram', message_at: t1 }
    )
    stage_quote = Psr::FunnelStage.create!(account: account, name: 'Em Orçamento', role: 'open_quote', position: 0)
    stage_paid = Psr::FunnelStage.create!(account: account, name: 'Pago', role: 'converted', position: 1)

    conversation.psr_stage_transitions.create!(
      account: account,
      stage: stage_quote,
      source: 'label',
      trigger_label: 'em-orcamento',
      entered_at: t1 + 5.minutes
    )
    conversation.psr_stage_transitions.create!(
      account: account,
      stage: stage_paid,
      source: 'viari',
      entered_at: t2
    )

    payload = described_class.new(conversation).as_json
    journey = payload[:journey]

    expect(journey.pluck(:kind)).to eq(%w[whatsapp_entry stage_transition stage_transition])
    expect(journey[1]).to eq(
      kind: 'stage_transition',
      label: 'Em Orçamento',
      detail: 'Label · em-orcamento',
      at: (t1 + 5.minutes).iso8601
    )
    expect(journey[2]).to eq(
      kind: 'stage_transition',
      label: 'Pago',
      detail: 'Viari',
      at: t2.iso8601
    )
  end

  it 'exposes ref_code_verified and resolved first_touch origin in payload and journey step' do
    t1 = Time.zone.parse('2026-11-28 09:00:00 UTC')
    t2 = Time.zone.parse('2026-11-30 10:00:00 UTC')

    Psr::ConversationAttribution.create!(
      conversation: conversation,
      resolution_method: 'ref_code',
      confidence: 99,
      origin_channel: 'tracked_link',
      origin_label: 'Google Ads',
      route_name: 'Site PSR',
      ref_code: 'GADS',
      first_touch_source: 'site',
      first_touch_medium: 'website',
      first_touch_referrer: 'https://www.google.com/search?q=caraiva',
      first_touch_at: t1,
      clicked_at: t2,
      message_at: t2 + 20.seconds,
      evidence: { 'layer' => 'ref_code', 'ref_code_verified' => true, 'first_touch_origin' => 'Google Orgânico' }
    )

    payload = described_class.new(conversation).as_json

    expect(payload[:attribution][:ref_code_verified]).to be(true)
    expect(payload[:attribution][:first_touch][:origin_label]).to eq('Google Orgânico')
    expect(payload[:journey].first).to include(kind: 'first_touch', label: 'Google Orgânico')
  end
end
