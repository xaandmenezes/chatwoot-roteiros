require 'rails_helper'

RSpec.describe 'PSR Lead Temperature API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:other_agent) { create(:user, account: account, role: :agent) }
  let(:admin) { create(:user, account: account, role: :administrator) }
  let!(:conversation) { create(:conversation, account: account, inbox: inbox, assignee: agent) }

  before do
    inbox.inbox_members.create!(user: agent)
    inbox.inbox_members.create!(user: other_agent)
  end

  after do
    Redis::Alfred.delete("PSR_TEMP_DEF:#{account.id}:v1")
  end

  describe 'GET /api/v1/accounts/:account_id/custom_attribute_definitions' do
    it 'checks authorization before provisioning and only ensures temperatura_lead for conversation attributes' do
      get "/api/v1/accounts/#{account.id}/custom_attribute_definitions", as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(account.custom_attribute_definitions.where(attribute_key: 'temperatura_lead')).to be_empty

      get "/api/v1/accounts/#{account.id}/custom_attribute_definitions",
          params: { attribute_model: 'contact_attribute' },
          headers: agent.create_new_auth_token,
          as: :json
      expect(response).to have_http_status(:ok)
      expect(account.custom_attribute_definitions.where(attribute_key: 'temperatura_lead')).to be_empty

      expect do
        get "/api/v1/accounts/#{account.id}/custom_attribute_definitions",
            params: { attribute_model: 'conversation_attribute' },
            headers: agent.create_new_auth_token,
            as: :json
      end.to not_change(Psr::FunnelStage, :count)
        .and not_change(Label, :count)

      expect(response).to have_http_status(:ok)
      temp_def = response.parsed_body.find { |item| item['attribute_key'] == 'temperatura_lead' }
      expect(temp_def).to include(
        'attribute_key' => 'temperatura_lead',
        'attribute_display_name' => 'Temperatura do Lead',
        'attribute_display_type' => 'list',
        'attribute_model' => 'conversation_attribute',
        'attribute_values' => ['morno', 'quente', 'muito quente']
      )
    end
  end

  describe 'POST /api/v1/accounts/:account_id/conversations/:id/custom_attributes' do
    it 'normalizes temperatura_lead on nil custom_attributes, clears blanks cleanly, and never creates labels' do
      # rubocop:disable Rails/SkipsModelValidations
      conversation.update_column(:custom_attributes, nil)
      # rubocop:enable Rails/SkipsModelValidations

      expect do
        post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes",
             params: { custom_attributes: { temperatura_lead: ' Quente ', origem: 'meta' }, merge: true },
             headers: agent.create_new_auth_token,
             as: :json
      end.not_to change(Label, :count)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['custom_attributes']).to eq('temperatura_lead' => 'quente', 'origem' => 'meta')
      expect(conversation.reload.custom_attributes).to eq('temperatura_lead' => 'quente', 'origem' => 'meta')

      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes",
           params: { custom_attributes: { temperatura_lead: '' }, merge: true },
           headers: agent.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['custom_attributes']).to eq('origem' => 'meta')
      expect(conversation.reload.custom_attributes).to eq('origem' => 'meta')
    end

    it 'returns 422 on invalid non-blank temperatura_lead values' do
      post "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/custom_attributes",
           params: { custom_attributes: { temperatura_lead: 'frio' }, merge: true },
           headers: agent.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to be_present
      expect(conversation.reload.custom_attributes).to be_nil
    end

    it 'enforces PSR_RESTRICTED_INBOX_ID and supervisor rules for updates and filtering' do
      Psr::CommercialSetupService.ensure_temperature_definition!(account)
      conversation.update!(custom_attributes: { 'temperatura_lead' => 'muito quente' })
      hidden_conv = create(:conversation, account: account, inbox: inbox, assignee: other_agent,
                                          custom_attributes: { 'temperatura_lead' => 'muito quente' })

      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        post "/api/v1/accounts/#{account.id}/conversations/#{hidden_conv.display_id}/custom_attributes",
             params: { custom_attributes: { temperatura_lead: 'morno' }, merge: true },
             headers: agent.create_new_auth_token,
             as: :json
        expect(response).to have_http_status(:unauthorized)

        post "/api/v1/accounts/#{account.id}/conversations/filter",
             params: {
               payload: [
                 {
                   attribute_key: 'temperatura_lead',
                   filter_operator: 'equal_to',
                   values: ['muito quente'],
                   query_operator: nil
                 }
               ]
             },
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['payload'].pluck('id')).to eq([conversation.display_id])

        inbox.inbox_members.find_by!(user: agent).update!(supervisor: true)

        post "/api/v1/accounts/#{account.id}/conversations/filter",
             params: {
               payload: [
                 {
                   attribute_key: 'temperatura_lead',
                   filter_operator: 'equal_to',
                   values: ['muito quente'],
                   query_operator: nil
                 }
               ]
             },
             headers: agent.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:ok)
        expect(response.parsed_body['payload'].pluck('id')).to contain_exactly(conversation.display_id, hidden_conv.display_id)
      end
    end
  end
end
