require 'rails_helper'

RSpec.describe 'PSR Label Mappings API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }

  describe 'GET /api/v1/accounts/:account_id/psr/label_mappings' do
    it 'returns unauthorized for unauthenticated users and non-admin agents' do
      get "/api/v1/accounts/#{account.id}/psr/label_mappings", as: :json
      expect(response).to have_http_status(:unauthorized)

      get "/api/v1/accounts/#{account.id}/psr/label_mappings", headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end

    it 'lists account mappings, supports mapping_type filter, and rejects invalid mapping_type' do
      origin = Psr::LabelMapping.create!(
        account: account,
        label_title: 'parceiro-vip',
        mapping_type: 'origin',
        canonical_value: 'Parceiro VIP',
        origin_channel: 'parceria',
        utm_source: 'parceiro',
        utm_medium: 'referral',
        priority: 3
      )
      passeio = Psr::LabelMapping.create!(
        account: account,
        label_title: 'caraiva',
        mapping_type: 'passeio',
        canonical_value: 'Caraíva'
      )
      Psr::LabelMapping.create!(
        account: other_account,
        label_title: 'other',
        mapping_type: 'origin',
        canonical_value: 'Other'
      )

      get "/api/v1/accounts/#{account.id}/psr/label_mappings", headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).to contain_exactly(origin.id, passeio.id)

      get "/api/v1/accounts/#{account.id}/psr/label_mappings",
          params: { mapping_type: 'origin' },
          headers: admin.create_new_auth_token,
          as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to eq(
        [
          {
            'id' => origin.id,
            'label_title' => 'parceiro-vip',
            'mapping_type' => 'origin',
            'canonical_value' => 'Parceiro VIP',
            'origin_channel' => 'parceria',
            'utm_source' => 'parceiro',
            'utm_medium' => 'referral',
            'priority' => 3,
            'active' => true
          }
        ]
      )

      get "/api/v1/accounts/#{account.id}/psr/label_mappings",
          params: { mapping_type: 'invalid' },
          headers: admin.create_new_auth_token,
          as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'POST /api/v1/accounts/:account_id/psr/label_mappings' do
    it 'creates a mapping and returns 422 on validation errors' do
      post "/api/v1/accounts/#{account.id}/psr/label_mappings",
           params: {
             label_mapping: {
               label_title: 'Dez-2026',
               mapping_type: 'travel_month',
               canonical_value: '2026-12',
               active: true
             }
           },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body['payload']).to include(
        'label_title' => 'dez-2026',
        'mapping_type' => 'travel_month',
        'canonical_value' => '2026-12'
      )

      post "/api/v1/accounts/#{account.id}/psr/label_mappings",
           params: {
             label_mapping: {
               label_title: 'dez-2026',
               mapping_type: 'travel_month',
               canonical_value: 'Duplicado'
             }
           },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'PATCH /api/v1/accounts/:account_id/psr/label_mappings/:id' do
    it 'updates own mapping and returns 404 for another account mapping' do
      mapping = Psr::LabelMapping.create!(account: account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Caraiva')
      foreign = Psr::LabelMapping.create!(account: other_account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Other')

      patch "/api/v1/accounts/#{account.id}/psr/label_mappings/#{mapping.id}",
            params: { label_mapping: { canonical_value: 'Caraíva', active: false } },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to include('canonical_value' => 'Caraíva', 'active' => false)

      patch "/api/v1/accounts/#{account.id}/psr/label_mappings/#{foreign.id}",
            params: { label_mapping: { canonical_value: 'Hacked' } },
            headers: admin.create_new_auth_token,
            as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'DELETE /api/v1/accounts/:account_id/psr/label_mappings/:id' do
    it 'deletes own mapping and returns 404 for another account mapping' do
      mapping = Psr::LabelMapping.create!(account: account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Caraíva')
      foreign = Psr::LabelMapping.create!(account: other_account, label_title: 'caraiva', mapping_type: 'passeio', canonical_value: 'Other')

      delete "/api/v1/accounts/#{account.id}/psr/label_mappings/#{mapping.id}",
             headers: admin.create_new_auth_token,
             as: :json
      expect(response).to have_http_status(:ok)
      expect(Psr::LabelMapping.exists?(mapping.id)).to be(false)

      delete "/api/v1/accounts/#{account.id}/psr/label_mappings/#{foreign.id}",
             headers: admin.create_new_auth_token,
             as: :json
      expect(response).to have_http_status(:not_found)
    end
  end
end
