require 'rails_helper'

RSpec.describe 'PSR Funnel Stages API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }

  describe 'GET /api/v1/accounts/:account_id/psr/funnel_stages' do
    it 'returns unauthorized for unauthenticated users and non-admin agents' do
      get "/api/v1/accounts/#{account.id}/psr/funnel_stages", as: :json
      expect(response).to have_http_status(:unauthorized)

      get "/api/v1/accounts/#{account.id}/psr/funnel_stages", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it 'returns ordered funnel stages scoped to Current.account' do
      s2 = Psr::FunnelStage.create!(account: account, name: 'Pago', role: 'converted', position: 1, label_titles: ['pago'])
      s1 = Psr::FunnelStage.create!(account: account, name: 'Lead', role: 'lead', position: 0, label_titles: ['lead'])
      Psr::FunnelStage.create!(account: other_account, name: 'Outro', role: 'other', position: 0)

      get "/api/v1/accounts/#{account.id}/psr/funnel_stages", headers: admin.create_new_auth_token, as: :json

      expect(response).to have_http_status(:ok)
      payload = response.parsed_body['payload']
      expect(payload.pluck('id')).to eq([s1.id, s2.id])
      expect(payload.first).to eq(
        'id' => s1.id,
        'name' => 'Lead',
        'slug' => 'lead',
        'role' => 'lead',
        'position' => 0,
        'color' => '#6366f1',
        'label_titles' => ['lead'],
        'active' => true
      )
    end
  end

  describe 'POST /api/v1/accounts/:account_id/psr/funnel_stages' do
    it 'creates a funnel stage and appends position automatically when omitted' do
      Psr::FunnelStage.create!(account: account, name: 'Lead', position: 0)

      post "/api/v1/accounts/#{account.id}/psr/funnel_stages",
           params: {
             funnel_stage: {
               name: 'Em Orçamento',
               role: 'open_quote',
               color: '#f59e0b',
               label_titles: %w[orcamento Orçamento],
               active: true
             }
           },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body['payload']).to include(
        'name' => 'Em Orçamento',
        'slug' => 'em-orcamento',
        'role' => 'open_quote',
        'position' => 1,
        'color' => '#f59e0b',
        'label_titles' => %w[orcamento orçamento],
        'active' => true
      )
    end

    it 'returns 422 on invalid attributes' do
      post "/api/v1/accounts/#{account.id}/psr/funnel_stages",
           params: { funnel_stage: { name: '', role: 'invalid' } },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/psr/funnel_stages/:id' do
    it 'updates own stage and returns 404 for another account stage' do
      stage = Psr::FunnelStage.create!(account: account, name: 'Lead', role: 'lead')
      foreign_stage = Psr::FunnelStage.create!(account: other_account, name: 'Foreign', role: 'lead')

      patch "/api/v1/accounts/#{account.id}/psr/funnel_stages/#{stage.id}",
            params: { funnel_stage: { name: 'Qualificado', label_titles: ['qualificado'] } },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('name' => 'Qualificado', 'label_titles' => ['qualificado'])

      patch "/api/v1/accounts/#{account.id}/psr/funnel_stages/#{foreign_stage.id}",
            params: { funnel_stage: { name: 'Hacked' } },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE /api/v1/accounts/:account_id/psr/funnel_stages/:id' do
    it 'deletes own stage and returns 404 for another account stage' do
      stage = Psr::FunnelStage.create!(account: account, name: 'Lead')
      foreign_stage = Psr::FunnelStage.create!(account: other_account, name: 'Foreign')

      delete "/api/v1/accounts/#{account.id}/psr/funnel_stages/#{stage.id}",
             headers: admin.create_new_auth_token,
             as: :json
      expect(response).to have_http_status(:ok)
      expect(Psr::FunnelStage.exists?(stage.id)).to be(false)

      delete "/api/v1/accounts/#{account.id}/psr/funnel_stages/#{foreign_stage.id}",
             headers: admin.create_new_auth_token,
             as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/psr/funnel_stages/reorder' do
    it 'reorders account stages and returns 422 on invalid ordered_ids' do
      s1 = Psr::FunnelStage.create!(account: account, name: 'Lead', position: 0)
      s2 = Psr::FunnelStage.create!(account: account, name: 'Orçamento', position: 1)
      s3 = Psr::FunnelStage.create!(account: account, name: 'Pago', position: 2)
      foreign_stage = Psr::FunnelStage.create!(account: other_account, name: 'Foreign', position: 0)

      patch "/api/v1/accounts/#{account.id}/psr/funnel_stages/reorder",
            params: { ordered_ids: [s3.id, s1.id, s2.id] },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).to eq([s3.id, s1.id, s2.id])
      expect(response.parsed_body['payload'].pluck('position')).to eq([0, 1, 2])

      # Rejects foreign, incomplete, duplicate, or empty ordered_ids
      [[s1.id, s2.id, foreign_stage.id], [s1.id, s2.id], [s1.id, s1.id, s2.id], []].each do |bad_ids|
        patch "/api/v1/accounts/#{account.id}/psr/funnel_stages/reorder",
              params: { ordered_ids: bad_ids },
              headers: admin.create_new_auth_token,
              as: :json
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end
end
