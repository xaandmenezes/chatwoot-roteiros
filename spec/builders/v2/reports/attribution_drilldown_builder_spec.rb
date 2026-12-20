require 'rails_helper'
require 'csv'

RSpec.describe V2::Reports::AttributionDrilldownBuilder do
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

  let(:paid_stage) do
    account.psr_funnel_stages.create!(
      name: 'Pago',
      slug: 'pago',
      role: 'converted',
      position: 2,
      color: '#10b981',
      label_titles: ['pago']
    )
  end

  let!(:conv_ad) do
    conv = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 11, 14, 0, 0))
    Psr::ConversationAttribution.create!(
      conversation: conv,
      resolution_method: 'ad_payload',
      confidence: 95,
      origin_channel: 'meta_ads',
      origin_label: 'Meta Ads',
      utm_source: 'facebook',
      utm_medium: 'cpc',
      utm_campaign: 'lal_views_reels',
      campaign_label: 'Lookalike Views Reels',
      utm_content: 'lal_car',
      content_label: '[LAL] Caraíva Normal x Balsa',
      route_name: 'Meta CTWA',
      passeio: 'Caraíva',
      travel_month: '2026-12',
      first_touch_source: 'instagram',
      first_touch_medium: 'social'
    )
    Psr::ConversationStageTransition.create!(
      account: account, conversation: conv, stage: paid_stage, source: 'viari', entered_at: Time.utc(2026, 11, 12, 15, 0, 0)
    )
    conv
  end

  let!(:conv_tag) do
    conv = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 14, 14, 0, 0))
    Psr::ConversationAttribution.create!(
      conversation: conv,
      resolution_method: 'tag_map',
      confidence: 55,
      origin_label: 'Indicação'
    )
    conv.update_labels(['caraiva-alta'])
    conv
  end

  let!(:conv_unknown) do
    create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 15, 14, 0, 0))
  end

  before do
    account.psr_funnel_stages.create!(
      name: 'Em orçamento', slug: 'em-orcamento', role: 'open_quote', position: 1, color: '#f59e0b', label_titles: ['orcamento']
    )
    conv_ref = create(:conversation, account: account, inbox: inbox, status: :resolved, created_at: Time.utc(2026, 11, 12, 14, 0, 0))
    Psr::ConversationAttribution.create!(
      conversation: conv_ref, resolution_method: 'ref_code', confidence: 99, origin_channel: 'tracked_link',
      origin_label: 'Google Ads', utm_source: 'google', utm_medium: 'cpc', utm_campaign: 'search_brand',
      campaign_label: 'Search Brand', content_label: 'Anúncio Texto A', route_name: 'Site PSR', route_slug: 'sitepsr',
      first_touch_source: 'google', first_touch_medium: 'cpc'
    )
    conv_ref.update_labels(%w[orcamento espelho-tag dezembro-tag])

    conv_rule = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 13, 14, 0, 0))
    Psr::ConversationAttribution.create!(
      conversation: conv_rule, resolution_method: 'attribution_rule', confidence: 85, origin_channel: 'meta_ads',
      origin_label: 'Meta Ads', utm_campaign: 'captacao_rj', campaign_label: 'Captação RJ',
      content_label: '[RJ] Rota do Descobrimento', passeio: 'Rota do Descobrimento', travel_month: '2027-01'
    )

    account.psr_label_mappings.create!(
      label_title: 'espelho-tag', mapping_type: 'passeio', canonical_value: 'Praia do Espelho', priority: 10
    )
    account.psr_label_mappings.create!(
      label_title: 'caraiva-alta', mapping_type: 'passeio', canonical_value: 'Caraíva', priority: 5
    )
    account.psr_label_mappings.create!(
      label_title: 'dezembro-tag', mapping_type: 'travel_month', canonical_value: '2026-12', priority: 10
    )
  end

  describe 'origin view (Origem Consolidada)' do
    it 'aggregates human-readable origins, origin_type badges, funnel rates, and shares' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'origin')
      )
      result = builder.build

      expect(result[:meta]).to include(view: 'origin', total_rows: 5)
      by_type = result[:rows].index_by { |row| row[:origin_type] }

      expect(by_type['ad']).to include(
        origin_label: 'Meta Ads',
        conversations_count: 1,
        converted_count: 1,
        conversion_rate: 100.0,
        open_quote_count: 0,
        open_quote_rate: 0.0,
        share_of_total: 20.0
      )
      expect(by_type['tracked_link']).to include(
        origin_label: 'Google Ads',
        conversations_count: 1,
        open_quote_count: 1,
        open_quote_rate: 100.0,
        converted_count: 0,
        conversion_rate: 0.0,
        share_of_total: 20.0
      )
      expect(by_type['text_rule']).to include(origin_label: 'Meta Ads', conversations_count: 1)
      expect(by_type['tag']).to include(origin_label: 'Indicação', conversations_count: 1)
      expect(by_type['unknown']).to include(origin_label: nil, conversations_count: 1)
    end

    it 'exports readable CSV columns for the origin view' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'origin')
      )
      parsed_csv = CSV.parse(builder.csv_export, headers: true)

      expect(parsed_csv.headers).to include('Origin', 'Origin Type', 'Leads', 'Share (%)', 'In Quote', 'Paid', 'CVR (%)')
      expect(parsed_csv.map { |row| [row['Origin'], row['Origin Type']] }).to include(
        ['Google Ads', 'Tracked Link'],
        ['Meta Ads', 'Ad'],
        ['Meta Ads', 'Text Rule'],
        %w[Indicação Tag],
        ['No Origin', 'No Origin']
      )
    end
  end

  describe 'campaigns view (Campanhas & Criativos)' do
    it 'groups by human-readable campaign_label and content_label' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'campaigns')
      )
      result = builder.build

      expect(result[:meta][:view]).to eq('campaigns')
      lal_row = result[:rows].find { |row| row[:campaign_label] == 'Lookalike Views Reels' }
      expect(lal_row).to include(
        content_label: '[LAL] Caraíva Normal x Balsa',
        origin_label: 'Meta Ads',
        origin_type: 'ad',
        conversations_count: 1,
        converted_count: 1,
        conversion_rate: 100.0
      )

      parsed_csv = CSV.parse(builder.csv_export, headers: true)
      expect(parsed_csv.headers).to include('Campaign', 'Creative / Content', 'Origin', 'Paid', 'CVR (%)')
      expect(parsed_csv.map { |row| row['Campaign'] }).to include('Lookalike Views Reels', 'Search Brand', 'Captação RJ')
    end
  end

  describe 'first_touch_bridge view (1º Toque → Ponte)' do
    it 'crosses contact first touch with conversation route/bridge' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'first_touch_bridge')
      )
      result = builder.build

      expect(result[:meta][:view]).to eq('first_touch_bridge')
      google_site = result[:rows].find { |row| row[:first_touch_label] == 'Google Ads' && row[:bridge_label] == 'Site PSR' }
      insta_meta = result[:rows].find { |row| row[:first_touch_label] == 'Instagram' && row[:bridge_label] == 'Meta CTWA' }

      expect(google_site).to include(conversations_count: 1, open_quote_count: 1, open_quote_rate: 100.0)
      expect(insta_meta).to include(conversations_count: 1, converted_count: 1, conversion_rate: 100.0)

      parsed_csv = CSV.parse(builder.csv_export, headers: true)
      expect(parsed_csv.headers).to include('First Touch', 'Entry Bridge', 'Leads', 'Paid', 'CVR (%)')
    end
  end

  describe 'passeio and travel_month views with PSR-104 label mappings' do
    it 'combines psr_conversation_attributions.passeio with active psr_label_mappings without double counting' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'passeio')
      )
      result = builder.build

      by_passeio = result[:rows].index_by { |row| row[:passeio] }
      expect(by_passeio['Caraíva']).to include(conversations_count: 2, converted_count: 1, conversion_rate: 50.0)
      expect(by_passeio['Praia do Espelho']).to include(conversations_count: 1, open_quote_count: 1)
      expect(by_passeio['Rota do Descobrimento']).to include(conversations_count: 1)
      expect(by_passeio[nil]).to include(conversations_count: 1)

      parsed_csv = CSV.parse(builder.csv_export, headers: true)
      expect(parsed_csv.headers.first).to eq('Tour')
      expect(parsed_csv.map { |row| row['Tour'] }).to include('Caraíva', 'Praia do Espelho', 'Unidentified Tour')
    end

    it 'combines psr_conversation_attributions.travel_month with active travel_month label mappings' do
      builder = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'travel_month')
      )
      result = builder.build

      by_month = result[:rows].index_by { |row| row[:travel_month] }
      expect(by_month['2026-12']).to include(conversations_count: 2, open_quote_count: 1, converted_count: 1, conversion_rate: 50.0)
      expect(by_month['2027-01']).to include(conversations_count: 1)
      expect(by_month[nil]).to include(conversations_count: 2)

      parsed_csv = CSV.parse(builder.csv_export, headers: true)
      expect(parsed_csv.headers.first).to eq('Travel Month')
      expect(parsed_csv.map { |row| row['Travel Month'] }).to include('2026-12', '2027-01', 'No Travel Month')
    end
  end

  describe 'V2::Reports::AttributionDrilldownBuilder' do
    it 'returns exact matching conversations for each view and stage_role' do
      origin_drilldown = described_class.new(
        account: account,
        user: admin,
        params: period_params.merge(view: 'origin', origin_label: 'Meta Ads', origin_type: 'ad')
      ).build
      expect(origin_drilldown[:meta]).to include(view: 'origin', total_count: 1, stage_role: 'all')
      expect(origin_drilldown[:payload].map { |item| item[:conversation][:id] }).to eq([conv_ad.id])
      expect(origin_drilldown[:payload].first[:attribution]).to include(
        origin_label: 'Meta Ads',
        campaign_label: 'Lookalike Views Reels',
        passeio: 'Caraíva'
      )

      passeio_all = described_class.new(
        account: account,
        user: admin,
        params: period_params.merge(view: 'passeio', passeio: 'Caraíva')
      ).build
      expect(passeio_all[:payload].map { |item| item[:conversation][:id] }).to contain_exactly(conv_ad.id, conv_tag.id)

      passeio_paid = described_class.new(
        account: account,
        user: admin,
        params: period_params.merge(view: 'passeio', passeio: 'Caraíva', stage_role: 'converted')
      ).build
      expect(passeio_paid[:payload].map { |item| item[:conversation][:id] }).to eq([conv_ad.id])

      unknown_origin = described_class.new(
        account: account,
        user: admin,
        params: period_params.merge(view: 'origin', origin_label: '__none__', origin_type: 'unknown')
      ).build
      expect(unknown_origin[:payload].map { |item| item[:conversation][:id] }).to eq([conv_unknown.id])
    end

    it 'enforces PermissionFilterService so restricted agents never see unauthorized conversations' do
      custom_role = create(:custom_role, account: account, permissions: %w[report_manage conversation_manage])
      restricted_agent = create(:user, account: account, role: :agent)
      AccountUser.find_by!(account: account, user: restricted_agent).update!(custom_role: custom_role)
      create(:inbox_member, inbox: inbox, user: restricted_agent, supervisor: false)

      conv_ad.update!(assignee: restricted_agent)
      hidden_conv = create(:conversation, account: account, inbox: other_inbox, created_at: Time.utc(2026, 11, 11, 16, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: hidden_conv, resolution_method: 'ad_payload', confidence: 95,
        origin_channel: 'meta_ads', origin_label: 'Meta Ads', passeio: 'Caraíva'
      )

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        drilldown = described_class.new(
          account: account,
          user: restricted_agent,
          params: period_params.merge(view: 'passeio', passeio: 'Caraíva')
        ).build

        expect(drilldown[:meta][:total_count]).to eq(1)
        expect(drilldown[:payload].map { |item| item[:conversation][:id] }).to eq([conv_ad.id])
      end
    end

    it 'raises ArgumentError when view or required drilldown filters are missing or invalid' do
      expect do
        described_class.new(account: account, user: admin, params: period_params)
      end.to raise_error(ArgumentError)

      expect do
        described_class.new(
          account: account, user: admin, params: period_params.merge(view: 'origin')
        )
      end.to raise_error(ArgumentError)

      expect do
        described_class.new(
          account: account, user: admin, params: period_params.merge(view: 'origin', origin_type: 'invalid')
        )
      end.to raise_error(ArgumentError)

      expect do
        described_class.new(
          account: account, user: admin, params: period_params.merge(view: 'campaigns', campaign_label: 'Foo')
        )
      end.to raise_error(ArgumentError)
    end

    it 'respects attribution_scope=first_touch on structured attributions in origin view and drilldown' do
      result = V2::Reports::AttributionReportBuilder.new(
        account: account,
        user: admin,
        params: period_params.merge(view: 'origin', attribution_scope: 'first_touch')
      ).build

      insta_row = result[:rows].find { |row| row[:origin_label] == 'Instagram' && row[:origin_type] == 'ad' }
      expect(insta_row).to include(conversations_count: 1, converted_count: 1)

      drilldown = described_class.new(
        account: account,
        user: admin,
        params: period_params.merge(attribution_scope: 'first_touch').merge(insta_row[:drilldown])
      ).build
      expect(drilldown[:payload].map { |item| item[:conversation][:id] }).to eq([conv_ad.id])
      expect(drilldown[:payload].first[:attribution][:origin_label]).to eq('Instagram')
    end

    it 'handles case-variant tags and whitespace-padded passeio values with exact drilldown parity' do
      conv_padded = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 15, 16, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_padded, resolution_method: 'ref_code', confidence: 99, passeio: '  Caraíva  '
      )

      result = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'passeio')
      ).build
      caraiva_row = result[:rows].find { |row| row[:passeio] == 'Caraíva' }
      expect(caraiva_row[:conversations_count]).to eq(3)

      drilldown = described_class.new(
        account: account, user: admin, params: period_params.merge(caraiva_row[:drilldown])
      ).build
      expect(drilldown[:meta][:total_count]).to eq(3)
      expect(drilldown[:payload].map { |item| item[:conversation][:id] }).to include(conv_padded.id, conv_ad.id, conv_tag.id)
    end

    it 'resolves Google Ads and Google Orgânico in first_touch scope, first_touch_bridge, and drilldown when first_touch_source is site' do
      conv_google_ads = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 15, 17, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_google_ads,
        resolution_method: 'ref_code',
        confidence: 99,
        origin_channel: 'tracked_link',
        origin_label: 'Google Ads',
        route_name: 'Site PSR',
        first_touch_source: 'site',
        first_touch_medium: 'website',
        first_touch_landing_path: '/passeios?gclid=xyz123',
        evidence: { 'layer' => 'ref_code', 'first_touch_origin' => 'Google Ads' }
      )
      conv_google_org = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 15, 18, 0, 0))
      Psr::ConversationAttribution.create!(
        conversation: conv_google_org,
        resolution_method: 'ref_code',
        confidence: 99,
        origin_channel: 'tracked_link',
        origin_label: 'Google Ads',
        route_name: 'Site PSR',
        first_touch_source: 'site',
        first_touch_medium: 'website',
        first_touch_referrer: 'https://www.google.com/search?q=porto+seguro'
      )

      bridge_result = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'first_touch_bridge')
      ).build
      org_bridge = bridge_result[:rows].find { |row| row[:first_touch_label] == 'Google Orgânico' && row[:bridge_label] == 'Site PSR' }
      expect(org_bridge).to include(conversations_count: 1)

      ft_result = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'origin', attribution_scope: 'first_touch')
      ).build
      ft_org_row = ft_result[:rows].find { |row| row[:origin_label] == 'Google Orgânico' }
      expect(ft_org_row).to include(conversations_count: 1)

      drilldown = described_class.new(
        account: account, user: admin, params: period_params.merge(attribution_scope: 'first_touch').merge(ft_org_row[:drilldown])
      ).build
      expect(drilldown[:payload].map { |item| item[:conversation][:id] }).to eq([conv_google_org.id])
      expect(drilldown[:payload].first[:attribution][:origin_label]).to eq('Google Orgânico')
    end

    it 'guards first_touch_referrer against cardinality explosion and matches case-variant generic sources' do
      contact_with_lead = create(:contact, account: account, custom_attributes: { 'lead_origin_source' => 'instagram' })
      conv_case = create(
        :conversation, account: account, inbox: inbox, contact: contact_with_lead,
                       status: :open, created_at: Time.utc(2026, 11, 15, 19, 0, 0)
      )
      Psr::ConversationAttribution.create!(
        conversation: conv_case, resolution_method: 'ref_code', confidence: 99,
        origin_channel: 'tracked_link', origin_label: 'Site PSR', route_name: 'Site PSR',
        first_touch_source: 'Site', first_touch_medium: 'website',
        first_touch_referrer: 'https://www.google.com/search?q=caraiva'
      )
      resolved_convs = %w[https://www.google.com/url?a=1 https://www.google.com/url?a=2].map do |ref_url|
        conv = create(:conversation, account: account, inbox: inbox, status: :open, created_at: Time.utc(2026, 11, 15, 20, 0, 0))
        Psr::ConversationAttribution.create!(
          conversation: conv, resolution_method: 'ref_code', confidence: 99,
          origin_channel: 'tracked_link', origin_label: 'Google Ads', route_name: 'Site PSR',
          first_touch_source: 'site', first_touch_medium: 'website',
          first_touch_referrer: ref_url, evidence: { 'layer' => 'ref_code', 'first_touch_origin' => 'Google Ads' }
        )
        conv
      end

      view_def = V2::Reports::Attribution::ViewDefinition.new(account: account, view: 'origin', attribution_scope: 'first_touch')
      resolved_scope = account.conversations.left_joins(:psr_conversation_attribution).joins(:contact)
                              .where(id: resolved_convs.map(&:id))
      expect(resolved_scope.distinct.pluck(*view_def.dimension_nodes).size).to eq(1)

      ft_result = V2::Reports::AttributionReportBuilder.new(
        account: account, user: admin, params: period_params.merge(view: 'origin', attribution_scope: 'first_touch')
      ).build
      ft_org_row = ft_result[:rows].find { |row| row[:origin_label] == 'Google Orgânico' }
      expect(ft_org_row).to include(conversations_count: 1)

      drilldown = described_class.new(
        account: account, user: admin, params: period_params.merge(attribution_scope: 'first_touch').merge(ft_org_row[:drilldown])
      ).build
      expect(drilldown[:payload].map { |item| item[:conversation][:id] }).to eq([conv_case.id])
    end
  end
end
