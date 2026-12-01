require 'rails_helper'

RSpec.describe 'Conversation sticker deliveries API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:chat_id) { '5511999999999@s.whatsapp.net' }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, additional_attributes: { 'whatsapp_jid' => chat_id }) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:bridge) { create(:user, account: account) }
  let(:sticker) { create(:sticker, :animated_webp, account: account, title: 'Abraco') }
  let(:headers) { agent.create_new_auth_token }
  let(:path) { api_v1_account_conversation_sticker_deliveries_path(account.id, conversation.display_id) }

  around do |example|
    with_modified_env(
      RYZE_INSTANCE_NAME: 'test-instance',
      RYZE_WEBHOOK_SECRET: 'test-secret',
      RYZE_EDIT_API_TOKEN: 'test-token',
      RYZE_INBOX_ID: inbox.id.to_s,
      RYZE_PILOT_CHAT_JID: chat_id,
      RYZE_NATIVE_BRIDGE_USER_ID: bridge.id.to_s,
      RYZE_EDIT_CONVERSATION_ID: conversation.reload.display_id.to_s
    ) { example.run }
  end

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  def delivery_params(overrides = {})
    {
      sticker_delivery: {
        sticker_id: sticker.id,
        attempt_key: 'attempt-1',
        file_version: sticker.file_version
      }.merge(overrides)
    }
  end

  def deliver(overrides = {})
    post path, params: delivery_params(overrides), headers: headers, as: :json
  end

  def payload
    response.parsed_body['payload']
  end

  describe 'POST create' do
    it 'sends a sticker message and returns the delivery payload with ryze_delivery_pending' do
      deliver

      expect(response).to have_http_status(:ok)
      expect(payload).to include(
        'sticker_id' => sticker.id,
        'conversation_id' => conversation.id,
        'file_version' => sticker.file_version,
        'in_reply_to_id' => nil
      )
      message = conversation.messages.sole
      expect(message).to be_sticker
      expect(payload['message_id']).to eq(message.id)
      expect(payload['message']).to include('id' => message.id, 'content_type' => 'sticker', 'ryze_delivery_pending' => true)
    end

    it 'supports quoting an existing message with in_reply_to' do
      reply_target = create(:message, account: account, inbox: inbox, conversation: conversation,
                                      message_type: :incoming, source_id: '3EB0REPLY99')

      deliver(in_reply_to: reply_target.id)

      expect(response).to have_http_status(:ok)
      expect(payload['in_reply_to_id']).to eq(reply_target.id)
      message = conversation.messages.outgoing.sole
      expect(message.content_attributes['in_reply_to']).to eq(reply_target.id)
      expect(message.content_attributes['in_reply_to_external_id']).to eq('3EB0REPLY99')
    end

    it 'replays idempotently on retry even if the sticker is archived afterward' do
      deliver
      first = payload
      sticker.update!(archived_at: Time.current)

      expect { deliver }.not_to change(conversation.messages, :count)
      expect(response).to have_http_status(:ok)
      expect(payload['id']).to eq(first['id'])
      expect(payload['message_id']).to eq(first['message_id'])
    end

    it 'returns 409 conflicts for archived stickers, version changes, and attempt mismatches' do
      sticker.update!(archived_at: Time.current)
      deliver
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('sticker_archived')

      sticker.update!(archived_at: nil)
      deliver(file_version: 'stale-version')
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('sticker_changed')

      deliver
      other_sticker = create(:sticker, account: account)
      deliver(sticker_id: other_sticker.id, file_version: other_sticker.file_version)
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('sticker_attempt_mismatch')
    end

    it 'returns 422 for unsupported conversations, invalid reply targets, and invalid attempt keys' do
      other_inbox = create(:inbox, account: account)
      create(:inbox_member, inbox: other_inbox, user: agent)
      other_conv = create(:conversation, account: account, inbox: other_inbox)
      post api_v1_account_conversation_sticker_deliveries_path(account.id, other_conv.display_id),
           params: delivery_params, headers: headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('sticker_channel_unsupported')

      private_note = create(:message, account: account, inbox: inbox, conversation: conversation, private: true)
      deliver(in_reply_to: private_note.id)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq('sticker_invalid_reply_target')

      deliver(attempt_key: '')
      expect(response).to have_http_status(:unprocessable_entity)
    end

    it 'returns 404 for stickers or conversations from another account' do
      other_account = create(:account)
      other_sticker = create(:sticker, account: other_account)

      deliver(sticker_id: other_sticker.id, file_version: other_sticker.file_version)
      expect(response).to have_http_status(:not_found)

      create(:conversation, account: other_account)
      other_conv = create(:conversation, account: other_account)
      post api_v1_account_conversation_sticker_deliveries_path(account.id, other_conv.display_id),
           params: delivery_params, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
    end
  end

  describe 'authorization and isolation' do
    it 'rejects unauthenticated requests, AgentBots, and agents without inbox access' do
      post path, params: delivery_params, as: :json
      expect(response).to have_http_status(:unauthorized)

      bot = create(:agent_bot, account: account)
      post path, params: delivery_params, headers: { 'api_access_token' => bot.access_token.token }, as: :json
      expect(response).to have_http_status(:unauthorized)

      outsider = create(:user, account: account, role: :agent)
      post path, params: delivery_params, headers: outsider.create_new_auth_token, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
  end
end
