require 'rails_helper'

RSpec.describe 'Internal Chat Channels API', type: :request do
  let(:account) { create(:account) }
  let(:other_account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account) }
  let(:other_agent) { create(:user, account: account) }
  let(:outsider) { create(:user, account: other_account) }
  let(:base_path) { "/api/v1/accounts/#{account.id}/internal_chat/channels" }

  describe 'POST /api/v1/accounts/:account_id/internal_chat/channels' do
    it 'allows creating 3 or more private channels in the same account without any limit' do
      %w[Operacoes Financeiro Diretoria].each do |channel_name|
        post base_path,
             params: { name: channel_name, channel_type: 'private_channel', member_ids: [agent.id] },
             headers: admin.create_new_auth_token,
             as: :json

        expect(response).to have_http_status(:created)
        expect(response.parsed_body['channel_type']).to eq('private_channel')
      end

      expect(account.internal_chat_channels.private_channel.count).to eq(3)
    end

    it 'ignores member_ids from other accounts when creating a channel' do
      post base_path,
           params: { name: 'Equipe', channel_type: 'private_channel', member_ids: [agent.id, outsider.id] },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      member_user_ids = response.parsed_body['members'].pluck('user_id')
      expect(member_user_ids).to contain_exactly(admin.id, agent.id)
      expect(member_user_ids).not_to include(outsider.id)
    end
  end

  describe 'private channel access and revocation' do
    let!(:private_channel) do
      InternalChat::ChannelCreateService.new(
        account: account,
        user: admin,
        params: { name: 'Privado', channel_type: 'private_channel', member_ids: [agent.id] }
      ).perform
    end

    it 'allows members to view and blocks non-members with 403' do
      get "#{base_path}/#{private_channel.id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['id']).to eq(private_channel.id)

      get "#{base_path}/#{private_channel.id}", headers: other_agent.create_new_auth_token
      expect(response).to have_http_status(:forbidden)

      get base_path, headers: other_agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload'].pluck('id')).not_to include(private_channel.id)
    end

    it 'immediately revokes access after removing a member' do
      get "#{base_path}/#{private_channel.id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)

      delete "#{base_path}/#{private_channel.id}/members/#{agent.id}", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)

      get "#{base_path}/#{private_channel.id}", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:forbidden)

      get "#{base_path}/#{private_channel.id}/messages", headers: agent.create_new_auth_token
      expect(response).to have_http_status(:forbidden)
    end
  end

  describe 'cross-account isolation' do
    let!(:other_channel) do
      InternalChat::ChannelCreateService.new(
        account: other_account,
        user: outsider,
        params: { name: 'Externo', channel_type: 'public_channel' }
      ).perform
    end

    it 'returns 404 when accessing a channel belonging to another account' do
      get "#{base_path}/#{other_channel.id}", headers: admin.create_new_auth_token
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'POST /api/v1/accounts/:account_id/internal_chat/channels/dm' do
    it 'creates and deduplicates a direct message between account members with participant names' do
      post "#{base_path}/dm", params: { user_id: agent.id }, headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      first_dm_id = response.parsed_body['id']
      expect(response.parsed_body['channel_type']).to eq('direct_message')
      expect(response.parsed_body['name']).to eq(agent.available_name)

      post "#{base_path}/dm", params: { user_id: admin.id }, headers: agent.create_new_auth_token, as: :json
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['id']).to eq(first_dm_id)
      expect(response.parsed_body['name']).to eq(admin.available_name)

      get "#{base_path}/#{first_dm_id}", headers: other_agent.create_new_auth_token
      expect(response).to have_http_status(:forbidden)
    end

    it 'returns the other participant name in the channels index for each DM participant' do
      dm_channel = InternalChat::DirectMessageService.new(
        account: account,
        user: admin,
        user_ids: [agent.id]
      ).perform

      get base_path, headers: admin.create_new_auth_token
      expect(response).to have_http_status(:ok)
      admin_dm = response.parsed_body['payload'].find { |channel| channel['id'] == dm_channel.id }
      expect(admin_dm['name']).to eq(agent.available_name)

      get base_path, headers: agent.create_new_auth_token
      expect(response).to have_http_status(:ok)
      agent_dm = response.parsed_body['payload'].find { |channel| channel['id'] == dm_channel.id }
      expect(agent_dm['name']).to eq(admin.available_name)
    end

    it 'returns all other participant names for a group direct message' do
      post "#{base_path}/dm",
           params: { user_ids: [agent.id, other_agent.id] },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['name'].split(', ')).to contain_exactly(agent.available_name, other_agent.available_name)
    end

    it 'rejects starting a DM with a user from another account' do
      post "#{base_path}/dm", params: { user_id: outsider.id }, headers: admin.create_new_auth_token, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end
end
