require 'rails_helper'

RSpec.describe V2::Reports::TrackingAuditBuilder do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:inbox) { create(:inbox, account: account) }
  let(:other_inbox) { create(:inbox, account: account) }
  let(:period_params) do
    {
      since: Time.utc(2026, 11, 10, 0, 0, 0).to_i.to_s,
      until: Time.utc(2026, 11, 16, 23, 59, 59).to_i.to_s,
      timezone: 'America/Sao_Paulo'
    }
  end

  def create_conv(attrs = {})
    contact = attrs.delete(:contact) || create(:contact, account: account)
    create(
      :conversation,
      { account: account, inbox: inbox, contact: contact, created_at: Time.utc(2026, 11, 12, 14, 0, 0) }.merge(attrs)
    )
  end

  describe '#build' do
    before do
      account.psr_label_mappings.create!(
        label_title: 'origem-meta', mapping_type: 'origin', canonical_value: 'Meta Ads', priority: 1
      )
      account.psr_label_mappings.create!(
        label_title: 'origem-google', mapping_type: 'origin', canonical_value: 'Google Ads', priority: 2
      )

      conv_ref = create_conv(created_at: Time.utc(2026, 11, 11, 14, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_ref, resolution_method: 'ref_code', confidence: 99,
        origin_channel: 'tracked_link', origin_label: 'Google Ads', ref_code: 'AB12'
      )
      conv_ref.update_labels(['origem-google'])

      conv_ad = create_conv(created_at: Time.utc(2026, 11, 12, 14, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_ad, resolution_method: 'ad_payload', confidence: 95,
        origin_channel: 'meta_ads', origin_label: 'Meta Ads'
      )
      conv_ad.update_labels(['origem-google'])

      conv_rule = create_conv(created_at: Time.utc(2026, 11, 13, 14, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_rule, resolution_method: 'attribution_rule', confidence: 85,
        origin_channel: 'meta_ads', origin_label: 'Meta Ads'
      )

      conv_window = create_conv(created_at: Time.utc(2026, 11, 14, 14, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_window, resolution_method: 'temporal_window', confidence: 65,
        origin_channel: 'tracked_link', origin_label: 'Site PSR'
      )

      conv_tag = create_conv(created_at: Time.utc(2026, 11, 15, 14, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_tag, resolution_method: 'tag_map', confidence: 55,
        origin_label: 'Meta Ads'
      )
      conv_tag.update_labels(['origem-google'])

      lid_contact = create(:contact, account: account, phone_number: nil, identifier: '12345678901234@lid')
      create_conv(contact: lid_contact, created_at: Time.utc(2026, 11, 15, 16, 0, 0))

      # Resolved LID (already has phone_number) should not count as unresolved LID
      resolved_lid = create(:contact, account: account, phone_number: '+5573999991111', identifier: '999999999999@lid')
      create_conv(contact: resolved_lid, created_at: Time.utc(2026, 11, 15, 17, 0, 0))

      # WhatsApp group should be excluded completely
      create_conv(additional_attributes: { 'whatsapp_jid' => '120363000999@g.us' })
    end

    it 'computes health KPIs, 5-layer distribution, ref_code preservation, and alignment matrix' do
      result = described_class.new(account: account, user: admin, params: period_params).build

      expect(result[:summary]).to include(
        total_conversations: 7,
        tracked_conversations: 5,
        unknown_conversations: 2,
        ref_code_count: 1,
        temporal_window_count: 1,
        click_matched_count: 2,
        click_candidates_count: 2,
        click_match_rate: 40.0,
        ref_code_preservation_rate: 50.0,
        compared_count: 2,
        aligned_count: 1,
        divergent_count: 1,
        alignment_rate: 50.0,
        unresolved_lid_count: 1
      )

      layers_by_key = result[:layers].index_by { |layer| layer[:key] }
      expect(layers_by_key['ref_code']).to include(confidence: 99, count: 1)
      expect(layers_by_key['ad_payload']).to include(confidence: 95, count: 1)
      expect(layers_by_key['attribution_rule']).to include(confidence: 85, count: 1)
      expect(layers_by_key['temporal_window']).to include(confidence: 65, count: 1)
      expect(layers_by_key['tag_map']).to include(confidence: 55, count: 1)
      expect(layers_by_key['unknown']).to include(confidence: 0, count: 2)
    end

    it 'builds alignment matrix and actionable samples for divergent, unknown, and unresolved LID' do
      result = described_class.new(account: account, user: admin, params: period_params).build

      expect(result[:alignment_matrix][:configured]).to be(true)
      expect(result[:alignment_matrix][:cells]).to contain_exactly(
        include(tracked_origin: 'Google Ads', manual_origin: 'Google Ads', count: 1, aligned: true),
        include(tracked_origin: 'Meta Ads', manual_origin: 'Google Ads', count: 1, aligned: false)
      )

      expect(result[:samples][:divergent].size).to eq(1)
      expect(result[:samples][:divergent].first).to include(tracked_origin: 'Meta Ads', manual_origin: 'Google Ads')
      expect(result[:samples][:unknown].size).to eq(2)
      expect(result[:samples][:unresolved_lid].size).to eq(1)
      expect(result[:samples][:unresolved_lid].first[:lid_identifier]).to eq('12345678901234@lid')
    end

    it 'filters by inbox_ids and enforces PermissionFilterService for restricted agents' do
      other_conv = create_conv(inbox: other_inbox)
      Psr::ConversationAttribution.create!(
        conversation: other_conv, resolution_method: 'ref_code', confidence: 99, origin_label: 'Instagram'
      )

      filtered = described_class.new(
        account: account, user: admin, params: period_params.merge(inbox_ids: [other_inbox.id])
      ).build
      expect(filtered[:summary][:total_conversations]).to eq(1)
      expect(filtered[:summary][:ref_code_count]).to eq(1)

      custom_role = create(:custom_role, account: account, permissions: %w[report_manage conversation_manage])
      agent = create(:user, account: account, role: :agent)
      AccountUser.find_by!(account: account, user: agent).update!(custom_role: custom_role)
      create(:inbox_member, inbox: other_inbox, user: agent)

      agent_result = described_class.new(account: account, user: agent, params: period_params).build
      expect(agent_result[:summary][:total_conversations]).to eq(1)
      expect(agent_result[:samples][:unknown]).to be_empty
    end

    it 'marks alignment_matrix as unconfigured when no origin label mappings exist' do
      account.psr_label_mappings.destroy_all
      result = described_class.new(account: account, user: admin, params: period_params).build

      expect(result[:alignment_matrix][:configured]).to be(false)
      expect(result[:alignment_matrix][:cells]).to be_empty
      expect(result[:samples][:divergent]).to be_empty
    end

    it 'handles configured origin mappings with no matching tags rows without SQL error' do
      account.psr_label_mappings.destroy_all
      account.psr_label_mappings.create!(
        label_title: 'etiqueta-nunca-usada', mapping_type: 'origin', canonical_value: 'TikTok Ads', priority: 1
      )

      result = described_class.new(account: account, user: admin, params: period_params).build
      expect(result[:alignment_matrix][:configured]).to be(true)
      expect(result[:alignment_matrix][:cells]).to be_empty
      expect(result[:samples][:divergent]).to be_empty
    end

    it 'excludes system-generated labels from alignment matrix and computes signal quality metrics' do
      account.psr_label_mappings.destroy_all
      account.psr_label_mappings.create!(
        label_title: 'link-rastreado', mapping_type: 'origin', canonical_value: 'Link rastreado', priority: 1
      )
      account.psr_label_mappings.create!(
        label_title: 'meta-ads', mapping_type: 'origin', canonical_value: 'Meta Ads', priority: 2
      )

      conv_verified = create_conv(created_at: Time.utc(2026, 11, 14, 15, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_verified, resolution_method: 'ref_code', confidence: 99,
        origin_channel: 'tracked_link', origin_label: 'Google Ads', ref_code: 'VER1',
        utm_campaign: 'verao', campaign_label: 'Verão', content_label: 'Criativo 1',
        evidence: { 'layer' => 'ref_code', 'ref_code_verified' => true }
      )
      conv_unverified = create_conv(created_at: Time.utc(2026, 11, 14, 16, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_unverified, resolution_method: 'ref_code', confidence: 50,
        origin_channel: 'tracked_link', origin_label: 'Link rastreado', ref_code: 'UNV1',
        evidence: { 'layer' => 'ref_code', 'ref_code_verified' => false, 'ad_conflict' => true }
      )

      result = described_class.new(account: account, user: admin, params: period_params).build

      expect(result[:alignment_matrix][:configured]).to be(false)
      expect(result[:alignment_matrix][:excluded_system_labels]).to contain_exactly('link-rastreado', 'meta-ads')
      expect(result[:quality]).to include(
        automatic_origin_count: 6,
        declared_only_count: 1,
        verified_ref_code_count: 1,
        unverified_ref_code_count: 1,
        unchecked_ref_code_count: 1,
        generic_tracked_link_count: 1,
        with_campaign_count: 1,
        with_creative_count: 1,
        conflicting_signals_count: 1
      )
      expect(result[:samples][:conflicts].map { |item| item[:id] }).to eq([conv_unverified.id])
      expect(result[:samples][:unverified_ref].map { |item| item[:ref_code] }).to eq(['UNV1'])
    end

    it 'short-circuits conflict and unverified ref sample queries when their counts are zero' do
      analyzer = V2::Reports::TrackingAudit::QualityAnalyzer.new(
        scoped_conversations: account.conversations.left_outer_joins(:psr_conversation_attribution),
        layer_counts: { 'ref_code' => 1, 'ad_payload' => 1, 'attribution_rule' => 1, 'temporal_window' => 1, 'tag_map' => 1, 'unknown' => 2 },
        sample_limit: 25
      )
      allow(analyzer).to receive(:load_samples).and_call_original

      result = analyzer.build

      expect(result[:metrics]).to include(conflicting_signals_count: 0, unverified_ref_code_count: 0)
      expect(result[:conflict_samples]).to eq([])
      expect(result[:unverified_ref_samples]).to eq([])
      expect(analyzer).not_to have_received(:load_samples)
    end
  end
end
