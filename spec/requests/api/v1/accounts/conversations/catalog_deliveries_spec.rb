require 'rails_helper'

RSpec.describe 'Conversation catalog deliveries API', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create(:inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:catalog) { create(:catalog, title: 'Praias do Nordeste') }
  let(:headers) { agent.create_new_auth_token }
  let(:path) { api_v1_account_conversation_catalog_deliveries_path(account.id, conversation.display_id) }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  def delivery_params(overrides = {})
    {
      catalog_delivery: {
        catalog_id: catalog.id,
        attempt_key: 'attempt-1',
        file_version: catalog.file_version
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
    it 'sends the catalog as a public outgoing message without a caption' do
      deliver

      expect(response).to have_http_status(:ok)
      expect(payload).to include(
        'catalog_id' => catalog.id,
        'conversation_id' => conversation.id,
        'file_version' => catalog.file_version
      )

      message = conversation.messages.sole
      expect(message).to be_outgoing
      expect(message.private?).to be(false)
      expect(message.content).to be_blank
      expect(payload['message_id']).to eq(message.id)
    end

    it 'uses the catalog title as filename and stores an independent PDF copy' do
      deliver

      attachment = conversation.messages.sole.attachments.sole
      expect(attachment.file_type).to eq('file')
      expect(attachment.file.filename.to_s).to eq('Praias do Nordeste.pdf')
      expect(attachment.file.content_type).to eq(Catalog::PDF_CONTENT_TYPE)
      expect(attachment.file.byte_size).to eq(catalog.file.byte_size)
      expect(attachment.file.download).to eq(catalog.file.download)
      expect(attachment.file.blob.id).not_to eq(catalog.file.blob.id)
    end

    it 'does not create a second message when the same attempt is retried' do
      deliver
      first = payload

      counts = [conversation.messages.count, CatalogDelivery.count, Attachment.count]
      deliver

      expect([conversation.messages.count, CatalogDelivery.count, Attachment.count]).to eq(counts)
      expect(response).to have_http_status(:ok)
      expect(payload['id']).to eq(first['id'])
      expect(payload['message_id']).to eq(first['message_id'])
    end

    it 'replays a completed attempt even after the catalog is archived' do
      deliver
      first = payload
      catalog.update!(archived_at: Time.current)

      expect { deliver }.not_to change(conversation.messages, :count)

      expect(response).to have_http_status(:ok)
      expect(payload['id']).to eq(first['id'])
    end

    it 'rejects a catalog that was archived after it was loaded' do
      catalog.update!(archived_at: Time.current)

      counts = [conversation.messages.count, CatalogDelivery.count]
      deliver

      expect([conversation.messages.count, CatalogDelivery.count]).to eq(counts)
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('catalog_archived')
    end

    it 'rejects a file version that no longer matches the catalog' do
      stale_version = catalog.file_version
      catalog.file.attach(io: StringIO.new('new version'), filename: 'new.pdf', content_type: Catalog::PDF_CONTENT_TYPE)
      catalog.save!

      counts = [conversation.messages.count, CatalogDelivery.count]
      deliver(file_version: stale_version)

      expect([conversation.messages.count, CatalogDelivery.count]).to eq(counts)
      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('catalog_changed')
    end

    it 'rejects reusing an attempt key for another catalog' do
      other_catalog = create(:catalog)
      deliver

      deliver(catalog_id: other_catalog.id, file_version: other_catalog.file_version)

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('catalog_attempt_mismatch')
      expect(conversation.messages.count).to eq(1)
    end

    it 'rejects reusing an attempt key for the same catalog with a different file version' do
      deliver
      catalog.file.attach(io: StringIO.new('new version'), filename: 'new.pdf', content_type: Catalog::PDF_CONTENT_TYPE)
      catalog.save!

      deliver(file_version: catalog.reload.file_version)

      expect(response).to have_http_status(:conflict)
      expect(response.parsed_body['error']).to eq('catalog_attempt_mismatch')
      expect(conversation.messages.count).to eq(1)
    end

    it 'returns 404 when catalog_id does not exist' do
      deliver(catalog_id: 0)

      expect(response).to have_http_status(:not_found)
      expect(conversation.messages).to be_empty
    end

    it 'returns 422 when attempt_key is blank or exceeds max length' do
      deliver(attempt_key: '')
      expect(response).to have_http_status(:unprocessable_entity)

      deliver(attempt_key: 'a' * (CatalogDelivery::MAX_ATTEMPT_KEY_LENGTH + 1))
      expect(response).to have_http_status(:unprocessable_entity)
      expect(conversation.messages).to be_empty
    end

    it 'keeps delivered messages and attachments after the catalog is replaced and archived' do
      deliver
      message = conversation.messages.sole
      attachment = message.attachments.sole
      delivered_blob_id = attachment.file.blob.id
      delivered_bytes = attachment.file.download

      catalog.file.attach(io: StringIO.new('replacement'), filename: 'replacement.pdf', content_type: Catalog::PDF_CONTENT_TYPE)
      catalog.save!
      catalog.update!(archived_at: Time.current)
      perform_enqueued_jobs(only: ActiveStorage::PurgeJob)

      message.reload
      expect(message.attachments.sole.file.blob.id).to eq(delivered_blob_id)
      expect(message.attachments.sole.file.download).to eq(delivered_bytes)
      expect(message.attachments.sole.file.filename.to_s).to eq('Praias do Nordeste.pdf')
      expect(CatalogDelivery.sole.message_id).to eq(message.id)
    end

    it 'accepts a PDF-typed file without inspecting its structure' do
      catalog = create(:catalog, title: 'PDF sem parser')
      catalog.file.attach(io: StringIO.new('not a real pdf'), filename: 'raw.pdf', content_type: Catalog::PDF_CONTENT_TYPE)
      catalog.save!

      deliver(catalog_id: catalog.id, file_version: catalog.reload.file_version)

      expect(response).to have_http_status(:ok)
      expect(conversation.messages.sole.attachments.sole.file.download).to eq('not a real pdf')
    end
  end

  describe 'authorization and isolation' do
    it 'returns unauthorized without credentials' do
      post path, params: delivery_params, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(conversation.messages).to be_empty
    end

    it 'rejects an AgentBot access token' do
      bot = create(:agent_bot, account: account)

      post path, params: delivery_params, headers: { 'api_access_token' => bot.access_token.token }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(conversation.messages).to be_empty
      expect(CatalogDelivery.count).to eq(0)
    end

    it 'denies an account member without access to the conversation inbox' do
      outsider = create(:user, account: account, role: :agent)

      post path, params: delivery_params, headers: outsider.create_new_auth_token, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(conversation.messages).to be_empty
      expect(CatalogDelivery.count).to eq(0)
    end

    it 'does not reach a conversation from another account' do
      other_account = create(:account)
      other_conversation = create(:conversation, account: other_account)
      other_path = api_v1_account_conversation_catalog_deliveries_path(account.id, other_conversation.display_id)

      post other_path, params: delivery_params, headers: headers, as: :json

      expect(response).to have_http_status(:not_found)
      expect(other_conversation.messages).to be_empty
      expect(CatalogDelivery.count).to eq(0)
    end

    it 'allows two agents in a restricted inbox to deliver the same catalog without blob reuse blocks' do
      restricted_inbox = create(:channel_api, account: account).inbox
      first_agent = create(:user, account: account, role: :agent)
      second_agent = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: restricted_inbox, user: first_agent)
      create(:inbox_member, inbox: restricted_inbox, user: second_agent)

      first_conversation = create(:conversation, account: account, inbox: restricted_inbox, assignee: first_agent)
      second_conversation = create(:conversation, account: account, inbox: restricted_inbox, assignee: second_agent)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: restricted_inbox.id.to_s) do
        post api_v1_account_conversation_catalog_deliveries_path(account.id, first_conversation.display_id),
             params: delivery_params(attempt_key: 'agent-1-attempt'),
             headers: first_agent.create_new_auth_token,
             as: :json
        expect(response).to have_http_status(:ok)

        post api_v1_account_conversation_catalog_deliveries_path(account.id, second_conversation.display_id),
             params: delivery_params(attempt_key: 'agent-2-attempt'),
             headers: second_agent.create_new_auth_token,
             as: :json
        expect(response).to have_http_status(:ok)
      end

      first_attachment = first_conversation.messages.sole.attachments.sole
      second_attachment = second_conversation.messages.sole.attachments.sole
      first_blob_id = first_attachment.file.blob.id
      second_blob_id = second_attachment.file.blob.id
      expect(first_blob_id).not_to eq(catalog.file.blob.id)
      expect(second_blob_id).to eq(first_blob_id)
    end

    it 'keeps per-conversation download isolation when two agents share the deduplicated catalog blob' do
      restricted_inbox = create(:channel_api, account: account).inbox
      first_agent = create(:user, account: account, role: :agent)
      second_agent = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: restricted_inbox, user: first_agent)
      create(:inbox_member, inbox: restricted_inbox, user: second_agent)

      first_conversation = create(:conversation, account: account, inbox: restricted_inbox, assignee: first_agent)
      second_conversation = create(:conversation, account: account, inbox: restricted_inbox, assignee: second_agent)

      with_modified_env(PSR_RESTRICTED_INBOX_ID: restricted_inbox.id.to_s) do
        post api_v1_account_conversation_catalog_deliveries_path(account.id, first_conversation.display_id),
             params: delivery_params(attempt_key: 'agent-1-iso'),
             headers: first_agent.create_new_auth_token,
             as: :json
        post api_v1_account_conversation_catalog_deliveries_path(account.id, second_conversation.display_id),
             params: delivery_params(attempt_key: 'agent-2-iso'),
             headers: second_agent.create_new_auth_token,
             as: :json

        first_attachment = first_conversation.messages.sole.attachments.sole
        second_attachment = second_conversation.messages.sole.attachments.sole

        get URI(first_attachment.file_url).request_uri, headers: first_agent.create_new_auth_token
        expect(response).to have_http_status(:ok)

        get URI(first_attachment.file_url).request_uri, headers: second_agent.create_new_auth_token
        expect(response).to have_http_status(:unauthorized)

        get URI(second_attachment.file_url).request_uri, headers: second_agent.create_new_auth_token
        expect(response).to have_http_status(:ok)

        get URI(second_attachment.file_url).request_uri, headers: first_agent.create_new_auth_token
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  describe 'Ryze webhook handoff' do
    let(:inbox) { create(:channel_api, account: account).inbox }
    let(:agent) { create(:user, account: account, role: :administrator) }
    let(:bridge_url) { 'https://bridge.example.test/ryze' }

    before do
      inbox.channel.update!(webhook_url: bridge_url)
      allow(Webhooks::Trigger).to receive(:execute)
    end

    it 'publishes the delivered PDF through the existing API inbox webhook' do
      with_modified_env(PSR_RESTRICTED_INBOX_ID: inbox.id.to_s) do
        perform_enqueued_jobs(only: [EventDispatcherJob, WebhookJob]) { deliver }
      end

      expect(response).to have_http_status(:ok)
      expect(Webhooks::Trigger).to have_received(:execute).with(
        bridge_url,
        hash_including(
          event: 'message_created',
          message_type: 'outgoing',
          content: nil,
          attachments: [hash_including(
            file_type: 'file',
            extension: 'pdf',
            content_type: Catalog::PDF_CONTENT_TYPE,
            file_size: catalog.file.byte_size,
            data_url: kind_of(String)
          )]
        ),
        :api_inbox_webhook,
        secret: inbox.channel.secret,
        delivery_id: a_kind_of(String)
      )
    end
  end
end
