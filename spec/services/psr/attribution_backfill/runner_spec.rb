require 'rails_helper'
require 'tmpdir'

RSpec.describe Psr::AttributionBackfill::Runner do
  let(:account) { create(:account) }
  let(:channel_api) { create(:channel_api, account: account) }
  let(:inbox) { channel_api.reload.inbox }
  let(:track_client) { instance_double(Psr::TrackClient, enabled?: true) }

  def create_historical_conversation(created_at:, **overrides)
    opts = { custom_attributes: {}, additional_attributes: {}, labels: [] }.merge(overrides)
    contact = create(:contact, account: account, identifier: opts[:identifier])
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: opts[:identifier] || SecureRandom.hex(6))
    conv = create(
      :conversation,
      account: account,
      inbox: inbox,
      contact: contact,
      contact_inbox: contact_inbox,
      custom_attributes: opts[:custom_attributes],
      additional_attributes: opts[:additional_attributes]
    )
    conv.update_labels(opts[:labels]) if opts[:labels].any?
    attach_historical_message(conv, contact, opts[:inbound_text], created_at) if opts[:inbound_text]
    stamp_conversation_times(conv, created_at, opts[:last_activity_at] || (created_at + 2.hours))
  end

  def attach_historical_message(conversation, contact, content, created_at)
    msg = create(
      :message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                message_type: :incoming, private: false, content: content,
                content_attributes: { 'umbler_historical_import' => true }
    )
    # rubocop:disable Rails/SkipsModelValidations
    msg.update_columns(created_at: created_at, updated_at: created_at)
    # rubocop:enable Rails/SkipsModelValidations
  end

  def stamp_conversation_times(conversation, created_at, activity_time)
    # rubocop:disable Rails/SkipsModelValidations
    conversation.update_columns(created_at: created_at, updated_at: activity_time, last_activity_at: activity_time)
    # rubocop:enable Rails/SkipsModelValidations
    conversation.reload
  end

  describe 'dry_run mode' do
    it 'simulates all layers and funnel transitions without writing to the database or calling track_psr' do
      Psr::FunnelStage.create!(account: account, name: 'Pago', role: 'converted', position: 1, label_titles: ['pago'])
      create_historical_conversation(created_at: 10.days.ago.change(usec: 0), inbound_text: 'Oi (ref: REF001)', labels: ['pago'])
      create_historical_conversation(created_at: 9.days.ago.change(usec: 0), inbound_text: 'vim pelo Site')
      create_historical_conversation(created_at: 8.days.ago.change(usec: 0), labels: ['google-ads'])
      create_historical_conversation(created_at: 7.days.ago.change(usec: 0), inbound_text: 'Grupo', identifier: '120363001@g.us')
      allow(track_client).to receive(:ref_code)

      result = described_class.new(account: account, client: track_client, dry_run: true, days_back: 30).perform

      expect(result).to have_attributes(
        dry_run: true, inspected: 4, skipped_groups: 1, eligible: 3, remote_candidates: 1,
        stage_transitions_eligible: 1, stage_transitions_created: 0,
        by_method: { 'ref_code' => 1, 'attribution_rule' => 1, 'tag_map' => 1 }
      )
      expect(Psr::ConversationAttribution.count).to eq(0)
      expect(Psr::ConversationStageTransition.count).to eq(0)
      expect(track_client).not_to have_received(:ref_code)
    end
  end

  describe 'apply mode, layer hierarchy, enrichment, and idempotency' do
    let!(:paid_stage) do
      Psr::FunnelStage.create!(account: account, name: 'Pago', role: 'converted', position: 1, label_titles: ['pago'])
    end

    before do
      Psr::LabelMapping.create!(account: account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Caraíva', priority: 1)
      Psr::LabelMapping.create!(account: account, label_title: 'dez2026', mapping_type: 'travel_month', canonical_value: '2026-12', priority: 1)
    end

    it 'populates all 4 active layers, enriches remotely, and is idempotent on repeat runs' do
      t_ref = 20.days.ago.change(usec: 0)
      conv_ref = create_historical_conversation(created_at: t_ref, inbound_text: 'Olá (ref: LINK99)', labels: ['dez2026'])
      conv_ad = create_historical_conversation(
        created_at: 15.days.ago.change(usec: 0),
        custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-55' },
        additional_attributes: { 'referral' => { 'source_url' => 'https://fb.me/ad-55' } },
        inbound_text: 'Quero info *LAL-CAR*'
      )
      conv_text = create_historical_conversation(created_at: 12.days.ago.change(usec: 0), inbound_text: 'vim pelo TikTok')
      conv_tag = create_historical_conversation(created_at: 10.days.ago.change(usec: 0), labels: %w[google-ads caraiva])

      allow(track_client).to receive(:ref_code).with('LINK99').and_return(
        'found' => true, 'utm_source' => 'instagram', 'utm_medium' => 'cpc',
        'utm_campaign' => 'lal_views_reels', 'passeio' => 'Trancoso',
        'route' => { 'id' => 7, 'name' => 'Trancoso', 'slug' => 'trancoso' },
        'clicked_at' => (t_ref - 45.seconds).iso8601
      )
      allow(track_client).to receive(:ad_enrichment)
        .with({ 'sourceUrl' => 'https://fb.me/ad-55', 'sourceId' => 'ad-55' }, text: 'Quero info *LAL-CAR*')
        .and_return('matched' => true, 'source' => 'meta', 'medium' => 'cpc', 'campaign' => 'captacao_rj', 'target_category' => 'Caraíva')

      first_run = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform
      second_run = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform

      expect(first_run).to have_attributes(created: 4, remote_hits: 2, upgraded: 0, errors: 0)
      expect(second_run).to have_attributes(created: 0, upgraded: 0, updated: 0, preserved: 4)
      expect(conv_ref.reload.psr_conversation_attribution).to have_attributes(
        resolution_method: 'ref_code', confidence: 99, route_name: 'Trancoso', passeio: 'Trancoso', travel_month: '2026-12'
      )
      expect(conv_ad.reload.psr_conversation_attribution).to have_attributes(
        resolution_method: 'ad_payload', confidence: 95, utm_campaign: 'captacao_rj', passeio: 'Caraíva'
      )
      expect(conv_text.reload.psr_conversation_attribution).to have_attributes(resolution_method: 'attribution_rule', confidence: 85)
      expect(conv_tag.reload.psr_conversation_attribution).to have_attributes(
        resolution_method: 'tag_map', confidence: 55, origin_label: 'Google Ads', passeio: 'Caraíva'
      )
      expect(track_client).to have_received(:ref_code).once
    end

    it 'creates historical funnel stage transitions idempotently without closing existing transitions' do
      created_at = 20.days.ago.change(usec: 0)
      activity_at = 18.days.ago.change(usec: 0)
      lead_stage = Psr::FunnelStage.create!(account: account, name: 'Lead', role: 'lead', position: 0, label_titles: ['novo-lead'])
      conv = create_historical_conversation(created_at: created_at, last_activity_at: activity_at, labels: ['pago'])
      existing_viari = conv.psr_stage_transitions.create!(
        account: account, stage: lead_stage, source: 'viari', entered_at: created_at
      )

      first_run = described_class.new(account: account, client: track_client, dry_run: false, enrich_remote: false, days_back: 30).perform
      second_run = described_class.new(account: account, client: track_client, dry_run: false, enrich_remote: false, days_back: 30).perform

      transition = conv.reload.psr_stage_transitions.find_by!(stage: paid_stage)
      expect(first_run.stage_transitions_created).to eq(1)
      expect(second_run.stage_transitions_created).to eq(0)
      expect(transition).to have_attributes(source: 'label', trigger_label: 'pago', exited_at: nil)
      expect(transition.entered_at).to be_within(1.second).of(activity_at)
      expect(existing_viari.reload.exited_at).to be_nil
      expect(conv.psr_funnel_stage_id).to eq(paid_stage.id)
    end

    it 'never overwrites higher confidence layers, upgrades lower layers, and enriches unenriched same-tier ref_code' do
      conv_high = create_historical_conversation(created_at: 6.days.ago.change(usec: 0), labels: %w[google-ads dez2026])
      Psr::StructuredAttributionService.call(
        conversation: conv_high,
        resolution_method: 'ref_code',
        attributes: { origin_channel: 'tracked_link', ref_code: 'KEEP99', route_name: 'Porto', utm_source: 'google' }
      )
      conv_low = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: 'Oi (ref: UPGR99)')
      Psr::StructuredAttributionService.call(
        conversation: conv_low,
        resolution_method: 'tag_map',
        attributes: { origin_channel: 'site', origin_label: 'Site' }
      )
      conv_same = create_historical_conversation(created_at: 4.days.ago.change(usec: 0), inbound_text: 'Oi (ref: SAME99)')
      Psr::StructuredAttributionService.call(
        conversation: conv_same,
        resolution_method: 'ref_code',
        attributes: { origin_channel: 'tracked_link', ref_code: 'SAME99', message_at: 4.days.ago.change(usec: 0) }
      )

      allow(track_client).to receive(:ref_code).with('UPGR99').and_return(
        'found' => true, 'utm_source' => 'instagram', 'utm_medium' => 'bio', 'route' => { 'name' => 'Trancoso' }
      )
      allow(track_client).to receive(:ref_code).with('SAME99').and_return(
        'found' => true, 'utm_source' => 'google', 'utm_medium' => 'cpc', 'route' => { 'name' => 'Arraial' }
      )

      result = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform
      repeat = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform

      expect(result).to have_attributes(preserved: 1, upgraded: 1, updated: 1, metadata_updated: 1)
      expect(repeat).to have_attributes(preserved: 3, upgraded: 0, updated: 0)
      expect(conv_high.reload.psr_conversation_attribution).to have_attributes(
        resolution_method: 'ref_code', ref_code: 'KEEP99', travel_month: '2026-12'
      )
      expect(conv_low.reload.psr_conversation_attribution).to have_attributes(resolution_method: 'ref_code', ref_code: 'UPGR99')
      expect(conv_same.reload.psr_conversation_attribution).to have_attributes(route_name: 'Arraial', utm_source: 'google')
      expect(track_client).to have_received(:ref_code).with('UPGR99').once
    end

    it 'opens circuit breaker on repeated track_psr failures while preserving local ref_code attributions' do
      c1 = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: '(ref: ERR001)')
      c2 = create_historical_conversation(created_at: 4.days.ago.change(usec: 0), inbound_text: '(ref: ERR002)')
      c3 = create_historical_conversation(created_at: 3.days.ago.change(usec: 0), inbound_text: '(ref: ERR003)')
      allow(track_client).to receive(:ref_code).and_raise(Psr::TrackClient::ConnectionError, 'timeout')

      result = described_class.new(
        account: account, client: track_client, dry_run: false, days_back: 30, max_remote_failures: 2
      ).perform

      expect(result).to have_attributes(created: 3, remote_errors: 2, remote_circuit_open: true)
      expect(track_client).to have_received(:ref_code).twice
      expect([c1, c2, c3].map { |c| c.reload.psr_conversation_attribution.ref_code }).to eq(%w[ERR001 ERR002 ERR003])
      expect(c1.psr_conversation_attribution.evidence['track_psr_checked']).to be_nil
    end

    it 'upgrades provisional ref_code rows to 99 and records unverified misses at confidence 50 without overwriting higher tiers' do
      conv_prov = create_historical_conversation(created_at: 6.days.ago.change(usec: 0), inbound_text: 'Oi (ref: PROV90)')
      Psr::ConversationAttribution.create!(
        conversation: conv_prov, resolution_method: 'ref_code', confidence: 90,
        origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'PROV90',
        evidence: { 'layer' => 'ref_code', 'ref_code' => 'PROV90', 'ref_code_verified' => false }
      )
      conv_miss = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: 'Oi (ref: MISS50)')
      conv_tag = create_historical_conversation(created_at: 4.days.ago.change(usec: 0), inbound_text: 'Oi (ref: MISS50)')
      Psr::StructuredAttributionService.call(
        conversation: conv_tag, resolution_method: 'tag_map', attributes: { origin_channel: 'site', origin_label: 'Site' }
      )

      allow(track_client).to receive(:ref_code).with('PROV90').and_return(
        'found' => true, 'utm_source' => 'google', 'utm_medium' => 'cpc', 'route' => { 'name' => 'Site PSR' }
      )
      allow(track_client).to receive(:ref_code).with('MISS50').and_return('found' => false)

      described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform
      repeat_run = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform

      expect(conv_prov.reload.psr_conversation_attribution).to have_attributes(confidence: 99, route_name: 'Site PSR')
      expect(conv_miss.reload.psr_conversation_attribution).to have_attributes(resolution_method: 'ref_code', confidence: 50)
      expect(conv_miss.psr_conversation_attribution.evidence).to include('track_psr_checked' => true, 'ref_code_verified' => false)
      expect(conv_tag.reload.psr_conversation_attribution).to have_attributes(resolution_method: 'tag_map', confidence: 55)
      expect(repeat_run.updated).to eq(0)
    end

    it 'keeps ad_payload misses free of ref_code_verified and treats nil ref_code responses as errors' do
      conv_ad_miss = create_historical_conversation(
        created_at: 3.days.ago.change(usec: 0),
        custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_ad_id' => 'ad-miss' },
        additional_attributes: { 'referral' => { 'source_url' => 'https://fb.me/ad-miss' } }
      )
      conv_nil = create_historical_conversation(created_at: 2.days.ago.change(usec: 0), inbound_text: 'Oi (ref: NIL404)')

      allow(track_client).to receive(:ad_enrichment).and_return('matched' => false)
      allow(track_client).to receive(:ref_code).with('NIL404').and_return(nil)

      result = described_class.new(account: account, client: track_client, dry_run: false, days_back: 30).perform

      expect(conv_ad_miss.reload.psr_conversation_attribution.evidence).to include('track_psr_checked' => true)
      expect(conv_ad_miss.psr_conversation_attribution.evidence).not_to have_key('ref_code_verified')
      expect(conv_nil.reload.psr_conversation_attribution.evidence).not_to include('ref_code_verified' => false)
      expect(result.remote_errors).to eq(1)
    end

    it 'skips checked confidence 50/90 ref_code rows when force_re_enrich is false while enriching unchecked provisional 90 rows' do
      Dir.mktmpdir do |dir|
        snapshot_path = File.join(dir, 'snap.jsonl')
        conv_checked_50 = create_historical_conversation(created_at: 6.days.ago.change(usec: 0), inbound_text: 'Oi (ref: CHK50)')
        Psr::ConversationAttribution.create!(
          conversation: conv_checked_50, resolution_method: 'ref_code', confidence: 50,
          origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'CHK50',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'CHK50', 'track_psr_checked' => true, 'ref_code_verified' => false }
        )
        conv_checked_90 = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: 'Oi (ref: CHK90)')
        Psr::ConversationAttribution.create!(
          conversation: conv_checked_90, resolution_method: 'ref_code', confidence: 90,
          origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'CHK90',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'CHK90', 'track_psr_checked' => true, 'ref_code_verified' => false }
        )
        conv_unchecked_90 = create_historical_conversation(created_at: 4.days.ago.change(usec: 0), inbound_text: 'Oi (ref: NEW90)')
        Psr::ConversationAttribution.create!(
          conversation: conv_unchecked_90, resolution_method: 'ref_code', confidence: 90,
          origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'NEW90',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'NEW90', 'ref_code_verified' => false }
        )

        allow(track_client).to receive(:ref_code).with('NEW90').and_return(
          'found' => true, 'utm_source' => 'google', 'utm_medium' => 'cpc', 'route' => { 'name' => 'Site PSR' }
        )

        result = described_class.new(
          account: account, client: track_client, dry_run: false, days_back: 30,
          force_re_enrich: false, snapshot_path: snapshot_path
        ).perform

        expect(result).to have_attributes(updated: 1, preserved: 2, snapshot_entries: 1)
        expect(conv_unchecked_90.reload.psr_conversation_attribution).to have_attributes(confidence: 99, route_name: 'Site PSR')
        expect(track_client).to have_received(:ref_code).with('NEW90').once
        expect(track_client).not_to have_received(:ref_code).with('CHK50')
        expect(track_client).not_to have_received(:ref_code).with('CHK90')
      end
    end

    it 're-enriches checked confidence 50 and 90 ref_code rows to 99 when force_re_enrich is true' do
      conv_50 = create_historical_conversation(created_at: 6.days.ago.change(usec: 0), inbound_text: 'Oi (ref: FRC50)')
      Psr::ConversationAttribution.create!(
        conversation: conv_50, resolution_method: 'ref_code', confidence: 50,
        origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'FRC50',
        evidence: { 'layer' => 'ref_code', 'ref_code' => 'FRC50', 'track_psr_checked' => true, 'ref_code_verified' => false }
      )
      conv_90 = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: 'Oi (ref: FRC90)')
      Psr::ConversationAttribution.create!(
        conversation: conv_90, resolution_method: 'ref_code', confidence: 90,
        origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'FRC90',
        evidence: { 'layer' => 'ref_code', 'ref_code' => 'FRC90', 'track_psr_checked' => true, 'ref_code_verified' => false }
      )

      allow(track_client).to receive(:ref_code).with('FRC50').and_return(
        'found' => true, 'utm_source' => 'google', 'utm_medium' => 'cpc', 'route' => { 'name' => 'Porto' }
      )
      allow(track_client).to receive(:ref_code).with('FRC90').and_return(
        'found' => true, 'utm_source' => 'instagram', 'utm_medium' => 'cpc', 'route' => { 'name' => 'Caraíva' }
      )

      result = described_class.new(
        account: account, client: track_client, dry_run: false, days_back: 30, force_re_enrich: true
      ).perform

      expect(result).to have_attributes(updated: 2, remote_hits: 2)
      expect(conv_50.reload.psr_conversation_attribution).to have_attributes(confidence: 99, route_name: 'Porto')
      expect(conv_90.reload.psr_conversation_attribution).to have_attributes(confidence: 99, route_name: 'Caraíva')
    end

    it 'downgrades unverified ref_code misses to 50 without downgrading verified rows or snapshotting no-op misses' do
      Dir.mktmpdir do |dir|
        snapshot_path = File.join(dir, 'miss_snap.jsonl')
        conv_verified = create_historical_conversation(created_at: 6.days.ago.change(usec: 0), inbound_text: 'Oi (ref: VER99)')
        Psr::ConversationAttribution.create!(
          conversation: conv_verified, resolution_method: 'ref_code', confidence: 99,
          origin_channel: 'tracked_link', origin_label: 'Google Ads', ref_code: 'VER99',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'VER99', 'track_psr_checked' => true, 'ref_code_verified' => true }
        )
        conv_unverified_legacy = create_historical_conversation(created_at: 5.days.ago.change(usec: 0), inbound_text: 'Oi (ref: LEG99)')
        Psr::ConversationAttribution.create!(
          conversation: conv_unverified_legacy, resolution_method: 'ref_code', confidence: 99,
          origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'LEG99',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'LEG99' }
        )
        conv_already_50 = create_historical_conversation(created_at: 4.days.ago.change(usec: 0), inbound_text: 'Oi (ref: DONE50)')
        Psr::ConversationAttribution.create!(
          conversation: conv_already_50, resolution_method: 'ref_code', confidence: 50,
          origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'DONE50',
          evidence: { 'layer' => 'ref_code', 'ref_code' => 'DONE50', 'track_psr_checked' => true, 'ref_code_verified' => false }
        )

        allow(track_client).to receive(:ref_code).and_return('found' => false)

        result = described_class.new(
          account: account, client: track_client, dry_run: false, days_back: 30,
          force_re_enrich: true, snapshot_path: snapshot_path
        ).perform

        expect(result).to have_attributes(remote_misses: 3, snapshot_entries: 1)
        expect(conv_verified.reload.psr_conversation_attribution).to have_attributes(confidence: 99)
        expect(conv_verified.psr_conversation_attribution.evidence['ref_code_verified']).to be(true)
        expect(conv_unverified_legacy.reload.psr_conversation_attribution).to have_attributes(confidence: 50)
        expect(conv_unverified_legacy.psr_conversation_attribution.evidence).to include(
          'track_psr_checked' => true, 'ref_code_verified' => false
        )
        expect(conv_already_50.reload.psr_conversation_attribution).to have_attributes(confidence: 50)
      end
    end
  end

  describe 'cursor pagination and scoping' do
    it 'paginates deterministically with composite cursor (created_at, id) even on tied timestamps' do
      tied_time = 10.days.ago.change(usec: 0)
      c1 = create_historical_conversation(created_at: tied_time, labels: ['instagram'])
      c2 = create_historical_conversation(created_at: tied_time, labels: ['site'])
      c3 = create_historical_conversation(created_at: tied_time, labels: ['google-ads'])

      page1 = described_class.new(
        account: account, client: track_client, dry_run: false, enrich_remote: false,
        days_back: 30, max_conversations: 2, batch_size: 2
      ).perform
      page2 = described_class.new(
        account: account, client: track_client, dry_run: false, enrich_remote: false,
        since: page1.stopped_at.iso8601(6), cursor_id: page1.stopped_id, max_conversations: 2, batch_size: 2
      ).perform

      expect(page1).to have_attributes(inspected: 2, created: 2, capped: true, stopped_id: c2.id)
      expect(page2).to have_attributes(inspected: 1, created: 1, capped: false, stopped_id: c3.id)
      expect([c1, c2, c3].all? { |conv| conv.reload.psr_conversation_attribution.present? }).to be(true)
    end

    it 'validates inbox ownership and cursor parameters' do
      other_account = create(:account)
      other_inbox = create(:channel_api, account: other_account).reload.inbox

      expect do
        described_class.new(account: account, inbox_id: other_inbox.id).perform
      end.to raise_error(ArgumentError, /does not belong to account/)

      expect do
        described_class.new(account: account, cursor_id: 10).perform
      end.to raise_error(ArgumentError, /cursor_id requires since/)
    end
  end
end
