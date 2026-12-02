require 'rails_helper'

RSpec.describe 'Internal Chat Messages API', type: :request do
  let(:account) { create(:account) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent_with_access) { create(:user, account: account) }
  let(:agent_without_access) { create(:user, account: account) }
  let!(:channel) do
    InternalChat::ChannelCreateService.new(
      account: account,
      user: admin,
      params: { name: 'Atendimento', channel_type: 'public_channel', member_ids: [agent_with_access.id, agent_without_access.id] }
    ).perform
  end
  let(:messages_path) { "/api/v1/accounts/#{account.id}/internal_chat/channels/#{channel.id}/messages" }

  describe 'POST /api/v1/accounts/:account_id/internal_chat/channels/:channel_id/messages' do
    it 'creates messages and clears drafts without enqueuing SendReplyJob' do
      patch "/api/v1/accounts/#{account.id}/internal_chat/channels/#{channel.id}/draft",
            params: { content: 'Rascunho pendente' },
            headers: agent_with_access.create_new_auth_token,
            as: :json
      expect(response).to have_http_status(:ok)

      expect do
        post messages_path,
             params: { content: 'Mensagem interna principal' },
             headers: agent_with_access.create_new_auth_token,
             as: :json
      end.not_to have_enqueued_job(SendReplyJob)

      expect(response).to have_http_status(:created)
      expect(InternalChat::Message.count).to eq(1)
      expect(Message.count).to eq(0)
      expect(channel.drafts.where(user: agent_with_access)).to be_empty
    end

    it 'creates thread replies and increments replies_count' do
      root = InternalChat::MessageCreateService.new(
        account: account, channel: channel, sender: agent_with_access, params: { content: 'Mensagem raiz' }
      ).perform

      post messages_path,
           params: { content: 'Resposta na thread', parent_id: root.id },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body['parent_id']).to eq(root.id)
      expect(root.reload.replies_count).to eq(1)
    end

    it 'supports file attachments and reactions' do
      file = Rack::Test::UploadedFile.new(Rails.root.join('spec/assets/avatar.png'), 'image/png')

      post messages_path,
           params: { content: 'Com anexo', attachments: [file] },
           headers: admin.create_new_auth_token

      expect(response).to have_http_status(:created)
      message_id = response.parsed_body['id']
      expect(response.parsed_body['attachments'].size).to eq(1)
      expect(response.parsed_body['attachments'].first['file_type']).to eq('image')

      post "#{messages_path}/#{message_id}/reactions",
           params: { emoji: '👍' },
           headers: agent_with_access.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)
      expect(response.parsed_body['payload'].first).to include('emoji' => '👍', 'count' => 1)

      delete "#{messages_path}/#{message_id}/reactions",
             params: { emoji: '👍' },
             headers: agent_with_access.create_new_auth_token,
             as: :json

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['payload']).to eq([])
    end
  end

  describe 'conversation mentions authorization' do
    let(:inbox) { create(:inbox, account: account) }
    let!(:conversation) { create(:conversation, account: account, inbox: inbox) }

    before do
      create(:inbox_member, inbox: inbox, user: agent_with_access)
    end

    it 'resolves conversation preview only for agents authorized by ConversationPolicy' do
      post messages_path,
           params: { content: "Favor conferir a conversa ##{conversation.display_id}" },
           headers: admin.create_new_auth_token,
           as: :json

      expect(response).to have_http_status(:created)

      get messages_path, headers: agent_with_access.create_new_auth_token
      expect(response).to have_http_status(:ok)
      authorized_mention = response.parsed_body['payload'].first['conversation_mentions'].first
      expect(authorized_mention).to include(
        'id' => conversation.id,
        'display_id' => conversation.display_id,
        'authorized' => true,
        'inbox_name' => inbox.name
      )

      get messages_path, headers: agent_without_access.create_new_auth_token
      expect(response).to have_http_status(:ok)
      unauthorized_mention = response.parsed_body['payload'].first['conversation_mentions'].first
      expect(unauthorized_mention).to eq(
        'id' => nil,
        'display_id' => conversation.display_id,
        'authorized' => false
      )
    end
  end
end
