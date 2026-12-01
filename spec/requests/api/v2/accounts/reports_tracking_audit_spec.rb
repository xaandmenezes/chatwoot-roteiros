require 'rails_helper'

RSpec.describe 'Api::V2::Accounts::ReportsController tracking_audit endpoint', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:inbox, account: account) }
  let(:since_epoch) { 6.days.ago.beginning_of_day.to_i.to_s }
  let(:until_epoch) { Time.current.end_of_day.to_i.to_s }

  before do
    conv = create(:conversation, account: account, inbox: inbox)
    Psr::ConversationAttribution.create!(
      conversation: conv, resolution_method: 'ref_code', confidence: 99,
      origin_channel: 'tracked_link', origin_label: 'Site PSR', ref_code: 'XY99'
    )
    create(:conversation, account: account, inbox: inbox)
  end

  describe 'GET /api/v2/accounts/:account_id/reports/tracking_audit' do
    it 'returns unauthorized for unauthenticated and non-permitted users' do
      get "/api/v2/accounts/#{account.id}/reports/tracking_audit"
      expect(response).to have_http_status(:unauthorized)

      get "/api/v2/accounts/#{account.id}/reports/tracking_audit",
          headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns tracking audit payload for administrator and isolates accounts' do
      foreign_account = create(:account)
      foreign_inbox = create(:inbox, account: foreign_account)
      create(:conversation, account: foreign_account, inbox: foreign_inbox)

      get "/api/v2/accounts/#{account.id}/reports/tracking_audit",
          params: { since: since_epoch, until: until_epoch },
          headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:success)
      body = response.parsed_body
      expect(body['summary']).to include('total_conversations' => 2, 'tracked_conversations' => 1, 'unknown_conversations' => 1)
      expect(body['layers'].size).to eq(6)
      expect(body['samples']['unknown'].size).to eq(1)
    end

    it 'returns unprocessable_entity for invalid parameters' do
      get "/api/v2/accounts/#{account.id}/reports/tracking_audit",
          params: { since: since_epoch, until: until_epoch, sample_limit: 'abc' },
          headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end
end
