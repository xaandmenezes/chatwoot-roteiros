require 'rails_helper'
require 'csv'

RSpec.describe V2::Reports::AttributionReportBuilder do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:inbox) { create(:inbox, account: account) }
  let(:other_inbox) { create(:inbox, account: account) }
  let(:base_time) { Time.utc(2026, 11, 20, 12, 0, 0) }
  let(:default_params) do
    {
      since: (base_time - 6.days).beginning_of_day.to_i.to_s,
      until: base_time.end_of_day.to_i.to_s
    }
  end

  def create_attributed_conversation(attrs = {})
    contact = attrs.delete(:contact) || create(:contact, account: account, custom_attributes: attrs.delete(:contact_custom_attributes) || {})
    create(
      :conversation,
      {
        account: account,
        inbox: inbox,
        contact: contact,
        created_at: base_time - 1.day
      }.merge(attrs)
    )
  end

  describe '#build' do
    context 'with session vs first_touch attribution scopes' do
      let(:contact) do
        create(
          :contact,
          account: account,
          custom_attributes: {
            'lead_origin_channel' => 'meta_ads',
            'lead_origin_source' => 'facebook',
            'lead_origin_medium' => 'cpc',
            'lead_origin_campaign' => 'lead_camp',
            'lead_origin_content' => 'lead_video',
            'lead_ad_id' => 'lead_ad_1'
          }
        )
      end

      before do
        create_attributed_conversation(
          contact: contact,
          status: :open,
          custom_attributes: {
            'session_origin_channel' => 'tracked_link',
            'session_origin_source' => 'instagram',
            'session_origin_medium' => 'bio',
            'session_origin_campaign' => 'session_camp',
            'session_ref_code' => 'ref-abc'
          }
        )
        create_attributed_conversation(
          status: :resolved,
          custom_attributes: {
            'session_origin_channel' => 'meta_ads',
            'session_origin_source' => 'facebook',
            'session_origin_medium' => 'cpc',
            'session_origin_campaign' => 'black_friday',
            'session_ad_id' => 'ad_999'
          }
        )
        create_attributed_conversation(status: :pending, custom_attributes: {})
      end

      it 'aggregates summary, rows, and meta using session attributes by default' do
        result = described_class.new(account: account, user: admin, params: default_params).build

        expect(result[:summary]).to eq(
          total_conversations: 3,
          attributed_conversations: 2,
          untracked_conversations: 1,
          attribution_rate: 66.67,
          open_conversations: 1,
          resolved_conversations: 1,
          by_channel: { meta_ads: 1, tracked_link: 1, untracked: 1 }
        )
        expect(result[:meta]).to eq(total_rows: 3, page: 1, per_page: 25)
        tracked_row = result[:rows].find { |r| r[:channel] == 'tracked_link' }
        expect(tracked_row).to include(campaign: 'session_camp', ref_codes: ['ref-abc'], open_count: 1, conversations_count: 1)
      end

      it 'reads contact lead_* attributes when attribution_scope is first_touch' do
        result = described_class.new(
          account: account,
          user: admin,
          params: default_params.merge(attribution_scope: 'first_touch')
        ).build

        expect(result[:summary][:by_channel]).to eq(meta_ads: 1, tracked_link: 0, untracked: 2)
        meta_row = result[:rows].find { |r| r[:channel] == 'meta_ads' }
        expect(meta_row).to include(campaign: 'lead_camp', content: 'lead_video', ad_ids: ['lead_ad_1'], open_count: 1)
      end
    end

    context 'with multiple details for the same origin' do
      before do
        %w[f e d c b a a].each_with_index do |code, index|
          create_attributed_conversation(
            status: index.zero? ? :resolved : :open,
            custom_attributes: {
              'session_origin_channel' => 'tracked_link',
              'session_origin_source' => 'instagram',
              'session_ref_code' => code,
              'session_ad_id' => code
            }
          )
        end
        create_attributed_conversation(custom_attributes: { 'session_origin_channel' => 'tracked_link', 'session_origin_source' => 'other' })
        create_attributed_conversation(custom_attributes: {})
      end

      it 'aggregates rows by origin and ranks distinct details by frequency then alphabetically' do
        result = described_class.new(account: account, user: admin, params: default_params).build
        row = result[:rows].find { |item| item[:source] == 'instagram' }

        expect(result[:rows].size).to eq(3)
        expect(row).to include(conversations_count: 7, open_count: 6, resolved_count: 1)
        expect(row).to include(ref_codes: %w[a b c d e], ref_codes_count: 6, ad_ids: %w[a b c d e], ad_ids_count: 6)
        expect(row).not_to have_key(:ref_code)
        expect(row).not_to have_key(:ad_id)
        expect(result[:rows].find { |item| item[:channel] == 'untracked' }).to include(ref_codes: [], ad_ids: [])
      end

      it 'exports top details and the remaining count' do
        csv = described_class.new(account: account, user: admin, params: default_params).csv_export
        row = CSV.parse(csv, headers: true).find { |item| item['Source'] == 'instagram' }

        expect(row['Ref Codes (top 5)']).to eq('a, b, c, d, e +1')
        expect(row['Ad IDs (top 5)']).to eq('a, b, c, d, e +1')
        expect(row.headers).not_to include('Ref Code', 'Ad ID')
      end
    end

    context 'when excluding WhatsApp groups and filtering by label without double counting' do
      before do
        label = create(:label, account: account, title: 'meta-ads')
        shared_contact = create(:contact, account: account)
        shared_contact.update_labels([label.title])

        conv = create_attributed_conversation(
          contact: shared_contact,
          custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'c1' },
          additional_attributes: { 'whatsapp_jid' => '5511999999999@s.whatsapp.net' }
        )
        conv.update_labels([label.title])

        group_conv = create_attributed_conversation(
          custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'c1' },
          additional_attributes: { 'whatsapp_jid' => '120363000123@g.us' }
        )
        group_conv.update_labels([label.title])

        create_attributed_conversation(
          inbox: other_inbox,
          custom_attributes: { 'session_origin_channel' => 'tracked_link', 'session_ref_code' => 'r1' }
        )
      end

      it 'excludes @g.us group chats and avoids duplicating rows when conversation and contact share label' do
        result = described_class.new(
          account: account,
          user: admin,
          params: default_params.merge(label: 'meta-ads')
        ).build

        expect(result[:summary][:total_conversations]).to eq(1)
        expect(result[:summary][:by_channel]).to eq(meta_ads: 1, tracked_link: 0, untracked: 0)
        expect(result[:rows].first[:conversations_count]).to eq(1)
      end

      it 'filters by origin_channel including untracked non-attributed values' do
        create_attributed_conversation(custom_attributes: { 'session_origin_channel' => 'organic' })

        result = described_class.new(
          account: account,
          user: admin,
          params: default_params.merge(origin_channel: 'untracked')
        ).build

        expect(result[:summary][:total_conversations]).to eq(1)
        expect(result[:rows].first[:channel]).to eq('untracked')
      end
    end

    context 'with permission and inbox supervision scoping' do
      let(:custom_role) { create(:custom_role, account: account, permissions: %w[report_manage conversation_manage]) }
      let(:supervisor) { create(:user, account: account, role: :agent) }
      let(:regular_agent) { create(:user, account: account, role: :agent) }

      before do
        AccountUser.find_by!(account: account, user: supervisor).update!(custom_role: custom_role)
        AccountUser.find_by!(account: account, user: regular_agent).update!(custom_role: custom_role)
        create(:inbox_member, inbox: inbox, user: supervisor, supervisor: true)
        create(:inbox_member, inbox: inbox, user: regular_agent, supervisor: false)

        create_attributed_conversation(assignee: regular_agent, custom_attributes: { 'session_origin_channel' => 'meta_ads' })
        create_attributed_conversation(assignee: supervisor, custom_attributes: { 'session_origin_channel' => 'tracked_link' })
        create_attributed_conversation(inbox: other_inbox, custom_attributes: { 'session_origin_channel' => 'meta_ads' })
      end

      it 'restricts non-supervisors on PSR_RESTRICTED_INBOX_ID while allowing supervisors' do
        with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
          agent_result = described_class.new(account: account, user: regular_agent, params: default_params).build
          supervisor_result = described_class.new(account: account, user: supervisor, params: default_params).build

          expect(agent_result[:summary][:total_conversations]).to eq(1)
          expect(agent_result[:summary][:by_channel][:meta_ads]).to eq(1)
          expect(supervisor_result[:summary][:total_conversations]).to eq(2)
        end
      end
    end

    context 'with timezone bucketing, sorting, pagination, and default range' do
      before do
        create_attributed_conversation(
          created_at: Time.utc(2026, 11, 20, 2, 0, 0),
          status: :open,
          custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'beta' }
        )
        create_attributed_conversation(
          created_at: Time.utc(2026, 11, 20, 2, 0, 0),
          status: :resolved,
          custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'alpha' }
        )
        create_attributed_conversation(
          created_at: Time.utc(2026, 11, 10, 12, 0, 0),
          status: :resolved,
          custom_attributes: { 'session_origin_channel' => 'tracked_link', 'session_origin_campaign' => 'gamma' }
        )
      end

      it 'buckets timeseries according to timezone_offset and group_by' do
        params = {
          since: Time.utc(2026, 11, 18, 0, 0, 0).to_i.to_s,
          until: Time.utc(2026, 11, 20, 23, 59, 59).to_i.to_s,
          group_by: 'day',
          timezone_offset: -3
        }
        result = described_class.new(account: account, user: admin, params: params).build
        nov19_ts = ActiveSupport::TimeZone[-3].local(2026, 11, 19, 0, 0, 0).to_i
        nov19_bucket = result[:timeseries].find { |b| b[:timestamp] == nov19_ts }

        expect(nov19_bucket).to include(meta_ads: 2, total: 2)
      end

      it 'supports week and month group_by' do
        week_params = {
          since: Time.utc(2026, 11, 1, 0, 0, 0).to_i.to_s,
          until: Time.utc(2026, 11, 25, 23, 59, 59).to_i.to_s,
          group_by: 'week'
        }
        week_result = described_class.new(account: account, user: admin, params: week_params).build
        month_result = described_class.new(account: account, user: admin, params: week_params.merge(group_by: 'month')).build

        expect(week_result[:timeseries].sum { |b| b[:total] }).to eq(3)
        expect(month_result[:timeseries].size).to eq(1)
        expect(month_result[:timeseries].first[:total]).to eq(3)
      end

      it 'sorts rows and paginates properly' do
        params = {
          since: Time.utc(2026, 11, 1, 0, 0, 0).to_i.to_s,
          until: Time.utc(2026, 11, 25, 23, 59, 59).to_i.to_s,
          sort_by: 'campaign',
          sort_order: 'asc',
          page: 2,
          per_page: 1
        }
        result = described_class.new(account: account, user: admin, params: params).build

        expect(result[:meta]).to eq(total_rows: 3, page: 2, per_page: 1)
        expect(result[:rows].first[:campaign]).to eq('beta')
      end

      it 'defaults to last 7 days when since and until are omitted' do
        travel_to base_time do
          result = described_class.new(account: account, user: admin, params: {}).build
          expect(result[:summary][:total_conversations]).to eq(2)
        end
      end
    end

    context 'with invalid parameters' do
      it 'raises ArgumentError for invalid ranges or options' do
        expect { described_class.new(account: account, user: admin, params: { since: base_time.to_i.to_s }) }.to raise_error(ArgumentError)
        expect { described_class.new(account: account, user: admin, params: { since: 'abc', until: '123' }) }.to raise_error(ArgumentError)
        expect do
          described_class.new(
            account: account,
            user: admin,
            params: { since: base_time.to_i.to_s, until: (base_time - 1.day).to_i.to_s }
          )
        end.to raise_error(ArgumentError)
        expect do
          described_class.new(
            account: account,
            user: admin,
            params: { since: (base_time - 13.months).to_i.to_s, until: base_time.to_i.to_s }
          )
        end.to raise_error(ArgumentError)
        expect do
          described_class.new(
            account: account,
            user: admin,
            params: { since: '99999999999999999999999', until: base_time.to_i.to_s }
          )
        end.to raise_error(ArgumentError)
        expect { described_class.new(account: account, user: admin, params: { group_by: 'year' }) }.to raise_error(ArgumentError)
        expect { described_class.new(account: account, user: admin, params: { origin_channel: 'google' }) }.to raise_error(ArgumentError)
      end

      it 'accepts inclusive 6-month and 12-month picker ranges and computes default_range in timezone' do
        ['6'.to_i, 12].each do |months|
          picker_since = (base_time - months.months).beginning_of_day.to_i.to_s
          picker_until = base_time.end_of_day.to_i.to_s
          expect do
            described_class.new(account: account, user: admin, params: { since: picker_since, until: picker_until })
          end.not_to raise_error
        end

        travel_to Time.utc(2026, 11, 29, 2, 0, 0) do
          params = V2::Reports::Attribution::Params.new({}, timezone: 'America/Sao_Paulo')
          expect(params.range.begin).to eq(Time.find_zone('America/Sao_Paulo').local(2026, 11, 21, 0, 0, 0))
        end
      end

      it 'skips mismatched detail rows in RowsAggregator without raising KeyError' do
        aggregator = V2::Reports::Attribution::RowsAggregator.new(
          counts: {
            rows: { ['meta_ads', 'instagram', 'cpc', 'Campanha A', nil, 0] => 2 },
            details: {
              ref_code: {},
              ad_id: { ['meta_ads', 'instagram', 'cpc', 'Campanha Concurrent', nil, 'ad-new'] => 1 }
            }
          },
          sort_by: 'conversations_count',
          sort_order: 'desc',
          page: 1,
          per_page: 25
        )

        expect(aggregator.paginated_rows.size).to eq(1)
        expect(aggregator.summary[:by_channel][:meta_ads]).to eq(2)
      end
    end
  end

  describe '#csv_export' do
    it 'neutralizes formula injection characters in CSV cells' do
      ['=CMD()', '+1', '-1', '@SUM(A1)', "\tcmd", "\rcmd"].each do |payload|
        create_attributed_conversation(
          custom_attributes: {
            'session_origin_channel' => 'meta_ads',
            'session_origin_campaign' => payload
          }
        )
      end

      csv_output = described_class.new(account: account, user: admin, params: default_params).csv_export
      parsed = CSV.parse(csv_output, headers: true)
      campaigns = parsed.map { |row| row['Campaign'] }

      expect(campaigns).to all(start_with("'"))
    end
  end
end
