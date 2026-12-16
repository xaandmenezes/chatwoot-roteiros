require 'rails_helper'

RSpec.describe Psr::AttributionBackfill::CandidateResolver do
  let(:account) { create(:account) }
  let(:channel_api) { create(:channel_api, account: account) }
  let(:inbox) { channel_api.reload.inbox }
  let(:contact) { create(:contact, account: account) }
  let(:contact_inbox) { create(:contact_inbox, contact: contact, inbox: inbox) }
  let(:config) { Psr::AttributionBackfill::Config.build(dry_run: true, include_contact_labels: include_contact_labels) }
  let(:include_contact_labels) { false }
  let(:loader) { Psr::AttributionBackfill::ChunkLoader.new(account: account, config: config) }
  let(:resolver) { described_class.new(account: account, include_contact_labels: include_contact_labels) }

  def build_conversation(custom_attributes: {}, additional_attributes: {}, labels: [], contact_labels: [])
    conv = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      custom_attributes: custom_attributes,
      additional_attributes: additional_attributes
    )
    conv.update_labels(labels) if labels.any?
    contact.update_labels(contact_labels) if contact_labels.any?
    conv.reload
  end

  def add_inbound_message(conversation, content:, created_at:, content_attributes: {})
    msg = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      sender: contact,
      message_type: :incoming,
      private: false,
      content: content,
      content_attributes: content_attributes
    )
    # rubocop:disable Rails/SkipsModelValidations
    msg.update_columns(created_at: created_at, updated_at: created_at)
    # rubocop:enable Rails/SkipsModelValidations
    msg.reload
  end

  def resolve_for(conversation)
    chunk_data = loader.load([conversation])
    resolver.resolve(conversation: conversation, chunk_data: chunk_data)
  end

  it 'resolves ref_code (99) over ad_payload, text rules, and tags even from historical Umbler messages' do
    conv = build_conversation(
      additional_attributes: { 'referral' => { 'source_id' => 'ad-999' } },
      labels: ['google-ads']
    )
    t1 = 10.days.ago.change(usec: 0)
    t2 = t1 + 15.seconds
    add_inbound_message(conv, content: 'Oi!', created_at: t1, content_attributes: { 'umbler_historical_import' => true })
    ref_msg = add_inbound_message(
      conv,
      content: 'Vim pelo Site [ref: abcd12]',
      created_at: t2,
      content_attributes: { 'umbler_historical_import' => true }
    )

    candidate = resolve_for(conv)

    expect(candidate.resolution_method).to eq('ref_code')
    expect(candidate.confidence).to eq(99)
    expect(candidate.attributes[:ref_code]).to eq('ABCD12')
    expect(candidate.attributes[:message_at]).to be_within(1.second).of(t2)
    expect(candidate.attributes[:evidence]).to include('layer' => 'ref_code', 'message_id' => ref_msg.id, 'backfill' => true)
    expect(candidate.remote_payload).to include(type: :ref_code, code: 'ABCD12')
  end

  it 'orders merged historical messages chronologically by created_at instead of id' do
    conv = build_conversation
    newer_live_at = 2.days.ago.change(usec: 0)
    older_umbler_at = 30.days.ago.change(usec: 0)

    add_inbound_message(conv, content: 'Oi, quero remarcar', created_at: newer_live_at)
    historical_first = add_inbound_message(
      conv,
      content: 'Olá, vim pelo Instagram!',
      created_at: older_umbler_at,
      content_attributes: { 'umbler_historical_import' => true }
    )

    candidate = resolve_for(conv)

    expect(candidate.resolution_method).to eq('attribution_rule')
    expect(candidate.confidence).to eq(85)
    expect(candidate.attributes[:utm_source]).to eq('instagram')
    expect(candidate.attributes[:utm_medium]).to eq('bio')
    expect(candidate.attributes[:evidence]['message_id']).to eq(historical_first.id)
    expect(candidate.attributes[:message_at]).to be_within(1.second).of(older_umbler_at)
  end

  it 'extracts ad_payload (95) with message referral and enriches locally via first inbound message text' do
    conv = build_conversation(labels: ['site'])
    msg_time = 5.days.ago.change(usec: 0)
    add_inbound_message(
      conv,
      content: 'Quero saber sobre Caraíva *LAL-CAR*',
      created_at: msg_time,
      content_attributes: {
        'referral' => { 'source_id' => 'ad-123', 'source_url' => 'https://fb.me/ad-123', 'headline' => 'Caraíva VIP' }
      }
    )

    candidate = resolve_for(conv)

    expect(candidate.resolution_method).to eq('ad_payload')
    expect(candidate.confidence).to eq(95)
    expect(candidate.attributes[:ad_id]).to eq('ad-123')
    expect(candidate.attributes[:ad_url]).to eq('https://fb.me/ad-123')
    expect(candidate.attributes[:ad_title]).to eq('Caraíva VIP')
    expect(candidate.attributes[:passeio]).to eq('Caraíva')
    expect(candidate.remote_payload).to eq(
      type: :ad_payload,
      ad_payload: { 'sourceUrl' => 'https://fb.me/ad-123', 'sourceId' => 'ad-123' },
      text: 'Quero saber sobre Caraíva *LAL-CAR*'
    )
  end

  it 'ignores ambiguous multiple ref codes and does not run text rules on a ref-code message' do
    conv = build_conversation(labels: ['instagram'])
    add_inbound_message(conv, content: 'vim pelo Site (ref: AAAA11) (ref: BBBB22)', created_at: 3.days.ago.change(usec: 0))

    candidate = resolve_for(conv)

    expect(candidate.resolution_method).to eq('tag_map')
    expect(candidate.confidence).to eq(55)
    expect(candidate.attributes[:origin_label]).to eq('Instagram')
  end

  it 'resolves PSR-104 custom origin, passeio, and travel_month mappings with optional contact label fallback' do
    Psr::LabelMapping.create!(
      account: account, label_title: 'parceiro-hotel', mapping_type: 'origin',
      canonical_value: 'Hotel Parceiro', origin_channel: 'parceria', utm_source: 'hotel', utm_medium: 'referral', priority: 1
    )
    Psr::LabelMapping.create!(account: account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Caraíva', priority: 1)
    Psr::LabelMapping.create!(account: account, label_title: 'dez2026', mapping_type: 'travel_month', canonical_value: '2026-12', priority: 1)

    conv = build_conversation(labels: ['caraiva'], contact_labels: %w[parceiro-hotel dez2026])
    chunk_data = loader.load([conv])

    expect(resolver.resolve(conversation: conv, chunk_data: chunk_data)).to be_nil

    contact_config = Psr::AttributionBackfill::Config.build(dry_run: true, include_contact_labels: true)
    contact_loader = Psr::AttributionBackfill::ChunkLoader.new(account: account, config: contact_config)
    contact_resolver = described_class.new(account: account, include_contact_labels: true)
    contact_chunk = contact_loader.load([conv])

    candidate = contact_resolver.resolve(conversation: conv, chunk_data: contact_chunk)
    metadata = contact_resolver.resolve_metadata(conversation: conv, chunk_data: contact_chunk)

    expect(candidate.resolution_method).to eq('tag_map')
    expect(candidate.attributes[:origin_label]).to eq('Hotel Parceiro')
    expect(metadata.passeio).to eq('Caraíva')
    expect(metadata.travel_month).to eq('2026-12')
  end
end
