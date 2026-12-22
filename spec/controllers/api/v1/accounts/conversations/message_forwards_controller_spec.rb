require 'rails_helper'

RSpec.describe 'Message forwarding', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:source) { create(:conversation, account: account, inbox: inbox, assignee: agent) }
  let(:message) { create(:message, account: account, conversation: source, content: 'Olá!', content_attributes: { translations: { en: 'Hi!' } }) }
  let(:contact) { create(:contact, account: account, name: 'Destino') }
  let(:destination) { create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent) }
  let(:path) { "/api/v1/accounts/#{account.id}/conversations/#{source.display_id}/messages/#{message.id}" }
  let(:target) { { conversation_display_id: destination.display_id, contact_id: contact.id } }
  let(:headers) { agent.create_new_auth_token }

  before do
    create(:inbox_member, inbox: inbox, user: agent)
  end

  describe 'POST forward_batch' do
    let(:batch_path) { "/api/v1/accounts/#{account.id}/conversations/#{source.display_id}/messages/forward_batch" }
    let(:earlier) { create(:message, conversation: source, account: account, created_at: 5.minutes.ago, content: 'Primeira') }
    let(:group) { create(:conversation, account: account, inbox: inbox) }
    let(:group_target) { { conversation_display_id: group.display_id, contact_id: group.contact_id } }

    around do |example|
      with_modified_env('RYZE_GROUPS_INBOX_ENABLED' => 'true', 'RYZE_INBOX_ID' => inbox.id.to_s) { example.run }
    end

    before do
      group.contact.update!(identifier: '123456789@g.us')
      group.contact_inbox.update!(source_id: group.contact.identifier)
    end

    def send_batch(ids, recipients)
      post batch_path, params: { message_ids: ids, targets: recipients }, headers: headers, as: :json
    end

    it 'orders and deduplicates messages and recipients for both contacts and groups' do
      send_batch([message.id, earlier.id, message.id], [target, group_target, target])
      expected = [
        { 'contact_id' => contact.id, 'accepted' => 2 },
        { 'contact_id' => group.contact_id, 'accepted' => 2 }
      ]
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body['results']).to eq(expected)
      [destination, group].each do |recipient|
        expect(recipient.messages.outgoing.order(:id).pluck(:content)).to eq(['Primeira', 'Olá!'])
      end
    end

    it 'rejects invalid input and over-limit requests before writing' do
      send_batch([message.id] * 31, [target])
      expect(response).to have_http_status(:unprocessable_entity)
      send_batch([message.id], [target] * 6)
      expect(response).to have_http_status(:unprocessable_entity)
      send_batch([message.id], [target.merge(contact_id: nil)])
      expect(response).to have_http_status(:unprocessable_entity)
      send_batch([], [target])
      expect(response).to have_http_status(:unprocessable_entity)
      expect(destination.messages.outgoing).to be_empty
    end

    it 'accepts the exact requested limits and collapses duplicate ids' do
      send_batch([message.id] * 30, [target] * 5)
      expect(response).to have_http_status(:ok)
      expect(destination.messages.outgoing.count).to eq(1)
    end

    it 'reports partial acceptance and continues after a rejected group' do
      group.contact.update!(blocked: true)
      send_batch([message.id, earlier.id], [group_target, target])
      expected = [
        { 'contact_id' => group.contact_id, 'accepted' => 0 },
        { 'contact_id' => contact.id, 'accepted' => 2 }
      ]
      expect(response.parsed_body['results']).to eq(expected)
      expect(destination.messages.outgoing.count).to eq(2)
      expect(group.messages.outgoing).to be_empty
    end

    it 'records zero for a destination the agent cannot access without blocking the others' do
      destination.update!(assignee: nil)
      group.update!(assignee: agent)
      with_modified_env('PSR_RESTRICTED_INBOX_ID' => inbox.id.to_s) do
        send_batch([message.id], [target, group_target])
      end

      expected = [
        { 'contact_id' => contact.id, 'accepted' => 0 },
        { 'contact_id' => group.contact_id, 'accepted' => 1 }
      ]
      expect(response.parsed_body['results']).to eq(expected)
      expect(destination.messages.outgoing).to be_empty
      expect(group.messages.outgoing.count).to eq(1)
    end

    it 'rejects the entire selection for a private or foreign source' do
      message.update!(private: true)
      other = create(:message, account: account, conversation: group)
      [message.id, other.id].each do |invalid_id|
        send_batch([earlier.id, invalid_id], [target])
        expect(response.parsed_body['results'].sole['accepted']).to eq(0)
      end
      expect(destination.messages.outgoing).to be_empty
    end

    it 'rolls back a destination if copying a later message fails and keeps other destinations independent' do
      failing_builder = instance_double(Messages::MessageBuilder)
      allow(Messages::MessageBuilder).to receive(:new).and_call_original
      allow(Messages::MessageBuilder).to receive(:new)
        .with(agent, destination, hash_including(content: 'Olá!'), api_token_request: false)
        .and_return(failing_builder)
      allow(failing_builder).to receive(:perform).and_raise(ActiveRecord::RecordInvalid.new(message))

      send_batch([message.id, earlier.id], [target, group_target])

      expected = [
        { 'contact_id' => contact.id, 'accepted' => 0 },
        { 'contact_id' => group.contact_id, 'accepted' => 2 }
      ]
      expect(response.parsed_body['results']).to eq(expected)
      expect(destination.messages.outgoing).to be_empty
      expect(group.messages.outgoing.count).to eq(2)
    end

    it 'returns one destination per contact when legacy conversations are duplicated' do
      duplicate = create(:conversation, account: account, inbox: inbox, contact: contact, assignee: agent)
      destination.update!(last_activity_at: 1.hour.ago)
      duplicate.update!(last_activity_at: Time.current)

      get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers

      expected = { 'id' => duplicate.display_id, 'contact_id' => contact.id, 'name' => 'Destino', 'group' => false }
      expect(response.parsed_body).to eq([expected])
    end
  end

  it 'sends a fresh outgoing message without copying source metadata or accepting arbitrary content' do
    post "#{path}/forward", params: target.merge(content: 'altered', private: true), headers: headers, as: :json

    expect(response).to have_http_status(:created)
    copy = destination.messages.outgoing.sole
    expect(copy).to have_attributes(content: 'Olá!', sender: agent, private: false, source_id: nil)
    expect(copy.content_attributes).not_to include('translations', 'in_reply_to', 'forwarded_message_id')
  end

  context 'with a WhatsApp group' do
    let(:message) { create(:message, :with_attachment, account: account, conversation: source, message_type: :outgoing) }

    around do |example|
      with_modified_env('RYZE_GROUPS_INBOX_ENABLED' => 'true', 'RYZE_INBOX_ID' => inbox.id.to_s) { example.run }
    end

    before do
      contact.update!(identifier: '123456789@g.us')
      destination.contact_inbox.update!(source_id: contact.identifier)
    end

    it 'identifies the group without returning its identifiers or messages' do
      get "#{path}/forward_targets", params: { q: 'dest' }, headers: headers

      expect(response.parsed_body).to eq([{ 'id' => destination.display_id, 'contact_id' => contact.id, 'name' => 'Destino', 'group' => true }])
    end

    it 'forwards the caption and stored file to the group' do
      post "#{path}/forward", params: target, headers: headers, as: :json

      expect(response).to have_http_status(:created)
      copy = destination.messages.outgoing.sole
      expect(copy.content).to eq(message.content)
      expect(copy.attachments.sole.file.blob).to eq(message.attachments.sole.file.blob)
    end

    it 'rejects a group whose contact was blocked after selection' do
      contact.update!(blocked: true)
      post "#{path}/forward", params: target, headers: headers, as: :json

      expect(response).to have_http_status(:unprocessable_entity)
      expect(destination.messages.outgoing).to be_empty
    end
  end

  context 'when starting a conversation' do
    let(:jid) { '5511999999999@s.whatsapp.net' }
    let(:binding) { create(:contact_inbox, inbox: inbox, contact: contact, source_id: jid) }
    let(:target) { { contact_id: contact.id, contact_inbox_id: binding.id } }

    around do |example|
      with_modified_env('RYZE_DIRECT_INBOX_ENABLED' => 'true', 'RYZE_GROUPS_INBOX_ENABLED' => 'true',
                        'RYZE_INBOX_ID' => inbox.id.to_s) { example.run }
    end

    before do
      contact.update!(identifier: jid)
      binding
    end

    it 'offers a verified contact binding and creates just one conversation even if the selection is replayed' do
      get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers
      expect(response.parsed_body).to eq([target.stringify_keys.merge('name' => 'Destino', 'group' => false)])

      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:created)
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
      expect(binding.conversations.sole.messages.outgoing.sole.content).to eq(message.content)
    end

    it 'refuses inconsistent identifiers without creating a conversation' do
      contact.update!(identifier: nil)
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
      expect(binding.conversations).to be_empty
    end

    it 'rolls back the conversation if the reply window is closed' do
      inbox.channel.update!(additional_attributes: { agent_reply_time_window: 24 })
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
      expect(binding.conversations).to be_empty
    end

    context 'with a group binding' do
      let(:jid) { '123456789@g.us' }

      it 'identifies the group before confirmation and preserves the group binding' do
        get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers
        expect(response.parsed_body).to eq([target.stringify_keys.merge('name' => 'Destino', 'group' => true)])
        post "#{path}/forward", params: target, headers: headers, as: :json
        expect(response).to have_http_status(:created)
        expect(Ryze::GroupConversations.group?(binding.conversations.sole)).to be(true)
        expect(binding.conversations.sole.messages.outgoing.sole.content).to eq(message.content)
      end
    end
  end

  it 'hides and refuses an unassigned destination in an assignment-restricted inbox' do
    destination.update!(assignee: nil)
    with_modified_env('PSR_RESTRICTED_INBOX_ID' => inbox.id.to_s) do
      get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers
      expect(response.parsed_body).to eq([])
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(destination.messages.outgoing).to be_empty
    end
  end

  it 'rejects a stale destination binding' do
    post "#{path}/forward", params: target.merge(contact_id: source.contact_id), headers: headers, as: :json

    expect(response).to have_http_status(:not_found)
    expect(destination.messages.outgoing).to be_empty
  end

  it 'checks access to the source even if the target is assigned to the agent' do
    source.update!(assignee: nil)
    with_modified_env('PSR_RESTRICTED_INBOX_ID' => inbox.id.to_s) do
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:unauthorized)
      expect(destination.messages.outgoing).to be_empty
    end
  end

  it 'rejects a target in another inbox' do
    other = create(:conversation, account: account, contact: contact)
    post "#{path}/forward", params: target.merge(conversation_display_id: other.display_id), headers: headers, as: :json
    expect(response).to have_http_status(:not_found)
    expect(other.messages.outgoing).to be_empty
  end

  it 'rejects private notes, failed messages and revoked content' do
    [{ private: true }, { private: false, status: :failed }, { status: :sent, content_attributes: { deleted: true } }].each do |attrs|
      message.update!(attrs)
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:unprocessable_entity)
    end
    expect(destination.messages.outgoing).to be_empty
  end
end
