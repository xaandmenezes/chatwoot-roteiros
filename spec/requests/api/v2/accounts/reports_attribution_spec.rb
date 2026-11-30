require 'rails_helper'
require 'csv'

RSpec.describe 'Api::V2::Accounts::ReportsController attribution endpoints', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:inbox, account: account) }
  let(:since_epoch) { 6.days.ago.beginning_of_day.to_i.to_s }
  let(:until_epoch) { Time.current.end_of_day.to_i.to_s }

  before do
    create(
      :conversation,
      account: account,
      inbox: inbox,
      status: :open,
      custom_attributes: {
        'session_origin_channel' => 'meta_ads',
        'session_origin_source' => 'facebook',
        'session_origin_campaign' => 'camp_1'
      }
    )
    create(
      :conversation,
      account: account,
      inbox: inbox,
      status: :resolved,
      custom_attributes: {
        'session_origin_channel' => 'tracked_link',
        'session_ref_code' => 'ref_1'
      }
    )
    create(:conversation, account: account, inbox: inbox, status: :open, custom_attributes: {})
  end

  describe 'GET /api/v2/accounts/:account_id/reports/attribution' do
    it 'returns unauthorized for unauthenticated requests' do
      get "/api/v2/accounts/#{account.id}/reports/attribution"
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns unauthorized for non-admin without report permission' do
      get "/api/v2/accounts/#{account.id}/reports/attribution",
          headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns attribution report JSON for administrator' do
      get "/api/v2/accounts/#{account.id}/reports/attribution",
          params: { since: since_epoch, until: until_epoch, group_by: 'day' },
          headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      body = response.parsed_body
      expect(body['summary']['total_conversations']).to eq(3)
      expect(body['summary']['by_channel']).to eq('meta_ads' => 1, 'tracked_link' => 1, 'untracked' => 1)
      expect(body['timeseries']).to be_an(Array)
      expect(body['rows'].size).to eq(3)
      expect(body['meta']).to include('total_rows' => 3, 'page' => 1, 'per_page' => 25)
      tracked_row = body['rows'].find { |row| row['channel'] == 'tracked_link' }
      expect(tracked_row).to include('ref_codes' => ['ref_1'], 'ref_codes_count' => 1, 'ad_ids' => [], 'ad_ids_count' => 0)
    end

    it 'allows custom_role user with report_manage and scopes conversations by inbox permission' do
      custom_role = create(:custom_role, account: account, permissions: %w[report_manage conversation_manage])
      AccountUser.find_by!(account: account, user: agent).update!(custom_role: custom_role)
      create(:inbox_member, inbox: inbox, user: agent, supervisor: false)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        get "/api/v2/accounts/#{account.id}/reports/attribution",
            params: { since: since_epoch, until: until_epoch },
            headers: agent.create_new_auth_token, as: :json

        expect(response).to have_http_status(:success)
        expect(response.parsed_body['summary']['total_conversations']).to eq(0)
      end
    end

    it 'returns unprocessable_entity for invalid parameters' do
      invalid_params = [
        { since: Time.current.to_i.to_s, until: 2.days.ago.to_i.to_s },
        { since: 13.months.ago.to_i.to_s, until: Time.current.to_i.to_s },
        { since: '99999999999999999999999', until: Time.current.to_i.to_s },
        { since: since_epoch, until: until_epoch, group_by: 'hour' },
        { since: since_epoch, until: until_epoch, origin_channel: 'invalid_channel' }
      ]

      invalid_params.each do |params|
        get "/api/v2/accounts/#{account.id}/reports/attribution",
            params: params,
            headers: admin.create_new_auth_token, as: :json
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  describe 'GET /api/v2/accounts/:account_id/reports/attribution_export' do
    it 'returns unauthorized for non-admin without report permission' do
      get "/api/v2/accounts/#{account.id}/reports/attribution_export",
          headers: agent.create_new_auth_token
      expect(response).to have_http_status(:unauthorized)
    end

    it 'exports CSV with expected headers and formula-injection protection' do
      create(
        :conversation,
        account: account,
        inbox: inbox,
        custom_attributes: {
          'session_origin_channel' => 'meta_ads',
          'session_origin_campaign' => '=HYPERLINK("http://evil")'
        }
      )

      get "/api/v2/accounts/#{account.id}/reports/attribution_export",
          params: { since: since_epoch, until: until_epoch },
          headers: admin.create_new_auth_token

      expect(response).to have_http_status(:success)
      expect(response.media_type).to eq('text/csv')
      expect(response.headers['Content-Disposition']).to eq('attachment; filename=attribution_report.csv')
      parsed = CSV.parse(response.body, headers: true)
      expect(parsed.map { |r| r['Campaign'] }).to include("'=HYPERLINK(\"http://evil\")")
    end

    it 'enforces cross-tenant isolation, unauthorized inbox_ids, and inbox_ids/assignee_id filters' do
      other_inbox = create(:inbox, account: account)
      foreign_account = create(:account)
      foreign_inbox = create(:inbox, account: foreign_account)

      own_conv = create(:conversation, account: account, inbox: inbox, assignee: agent,
                                       custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'C1' })
      create(:conversation, account: account, inbox: other_inbox,
                            custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'C2' })
      create(:conversation, account: foreign_account, inbox: foreign_inbox,
                            custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'Foreign' })

      custom_role = create(:custom_role, account: account, permissions: %w[report_manage conversation_manage])
      AccountUser.find_by!(account: account, user: agent).update!(custom_role: custom_role)
      create(:inbox_member, inbox: inbox, user: agent)

      get "/api/v2/accounts/#{account.id}/reports/attribution",
          params: { since: since_epoch, until: until_epoch, inbox_ids: [other_inbox.id, foreign_inbox.id].join(',') },
          headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:success)
      expect(response.parsed_body['summary']['total_conversations']).to eq(0)

      get "/api/v2/accounts/#{account.id}/reports/attribution",
          params: { since: since_epoch, until: until_epoch, inbox_ids: "#{inbox.id},#{other_inbox.id}", assignee_id: agent.id },
          headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:success)
      expect(response.parsed_body['summary']['total_conversations']).to eq(1)
      expect(response.parsed_body['rows'].first['campaign']).to eq(own_conv.custom_attributes['session_origin_campaign'])
    end

    it 'returns unprocessable_entity for invalid parameters' do
      get "/api/v2/accounts/#{account.id}/reports/attribution_export",
          params: { origin_channel: 'bad' },
          headers: admin.create_new_auth_token

      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'exports CSV with first_touch scope and enforces inbox permissions for non-admins' do
      other_inbox = create(:inbox, account: account)
      contact = create(:contact, account: account,
                                 custom_attributes: { 'lead_origin_channel' => 'tracked_link', 'lead_origin_campaign' => 'Primeiro Toque' })
      create(:conversation, account: account, inbox: inbox, contact: contact,
                            custom_attributes: { 'session_origin_channel' => 'meta_ads', 'session_origin_campaign' => 'Sessao' })
      create(:conversation, account: account, inbox: other_inbox,
                            custom_attributes: { 'lead_origin_channel' => 'meta_ads', 'lead_origin_campaign' => 'Bloqueado' })

      custom_role = create(:custom_role, account: account, permissions: %w[report_manage conversation_manage])
      AccountUser.find_by!(account: account, user: agent).update!(custom_role: custom_role)
      create(:inbox_member, inbox: inbox, user: agent)

      get "/api/v2/accounts/#{account.id}/reports/attribution_export",
          params: { since: since_epoch, until: until_epoch, attribution_scope: 'first_touch' },
          headers: agent.create_new_auth_token

      expect(response).to have_http_status(:success)
      parsed = CSV.parse(response.body, headers: true)
      campaigns = parsed.map { |r| r['Campaign'] }
      expect(campaigns).to include('Primeiro Toque')
      expect(campaigns).not_to include('Bloqueado', 'Sessao')
    end
  end
end
