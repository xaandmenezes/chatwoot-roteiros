require 'rails_helper'

RSpec.describe 'Conversation message stickers API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:admin) { create(:user, :administrator, account: account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:message) { create(:message, :with_attachment, account: account, inbox: inbox, conversation: conversation, content: nil) }
  let(:admin_headers) { admin.create_new_auth_token }
  let(:agent_headers) { agent.create_new_auth_token }
  let(:path) { save_sticker_api_v1_account_conversation_message_path(account.id, conversation.display_id, message.id) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  def sticker_params(overrides = {})
    {
      sticker: {
        title: 'Figurinha Recebida',
        category: 'Clientes',
        pack_name: 'Custom Pack',
        pack_publisher: 'PSR'
      }.merge(overrides)
    }
  end

  def payload
    response.parsed_body['payload']
  end

  describe 'POST save_sticker' do
    it 'saves the message image attachment as a new account sticker with 201 Created' do
      source_blob = message.attachments.sole.file.blob

      expect do
        post path, params: sticker_params, headers: admin_headers, as: :json
      end.to change(account.stickers, :count).by(1)

      expect(response).to have_http_status(:created)
      expect(payload).to include(
        'title' => 'Figurinha Recebida',
        'category' => 'Clientes',
        'pack_name' => 'Custom Pack',
        'pack_publisher' => 'PSR',
        'content_type' => 'image/png',
        'width' => 256,
        'height' => 256
      )
      saved = Sticker.find(payload['id'])
      expect(saved.source_message).to eq(message)
      expect(saved.file.blob.id).not_to eq(source_blob.id)
    end

    it 'returns 403 for non-admin agents' do
      expect do
        post path, params: sticker_params, headers: agent_headers, as: :json
      end.not_to change(Sticker, :count)

      expect(response).to have_http_status(:forbidden)
    end

    it 'returns 422 for deleted messages, messages without an image attachment, or blank title' do
      post path, params: sticker_params(title: ''), headers: admin_headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)

      no_attachment = create(:message, account: account, inbox: inbox, conversation: conversation)
      post save_sticker_api_v1_account_conversation_message_path(account.id, conversation.display_id, no_attachment.id),
           params: sticker_params, headers: admin_headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('sticker_source_invalid')

      message.update!(content_attributes: { deleted: true })
      post path, params: sticker_params, headers: admin_headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('sticker_source_invalid')
    end

    it 'returns 404 for messages from another conversation and 401 for unauthorized callers' do
      other_message = create(:message, :with_attachment, account: account, inbox: inbox)
      post save_sticker_api_v1_account_conversation_message_path(account.id, conversation.display_id, other_message.id),
           params: sticker_params, headers: admin_headers, as: :json
      expect(response).to have_http_status(:not_found)

      post path, params: sticker_params, as: :json
      expect(response).to have_http_status(:unauthorized)

      bot = create(:agent_bot, account: account)
      post path, params: sticker_params, headers: { 'api_access_token' => bot.access_token.token }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
