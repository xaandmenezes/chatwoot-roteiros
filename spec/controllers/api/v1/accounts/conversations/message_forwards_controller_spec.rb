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
        .with(agent, destination, hash_including(content: 'Olá!'), api_token_request: false, blob_reuse_actor: agent)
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

    it 'finds an eligible destination after more than 15 duplicate candidates' do
      duplicate_contact = create(:contact, account: account, name: 'Destino repetido')
      duplicate_binding = create(:contact_inbox, contact: duplicate_contact, inbox: inbox)
      16.times do |index|
        create(:conversation, account: account, inbox: inbox, contact: duplicate_contact, contact_inbox: duplicate_binding,
                              assignee: agent, last_activity_at: Time.current - index.seconds)
      end
      final_contact = create(:contact, account: account, name: 'Destino final')
      final_binding = create(:contact_inbox, contact: final_contact, inbox: inbox)
      create(:conversation, account: account, inbox: inbox, contact: final_contact, contact_inbox: final_binding,
                            assignee: agent, last_activity_at: 1.day.ago)

      get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers

      expect(response.parsed_body.map { |row| row['name'] }).to include('Destino final')
    end

    it 'caps search results at 15 unique eligible contacts' do
      17.times do |index|
        limit_contact = create(:contact, account: account, name: "Limite busca #{index}")
        create(:conversation, account: account, inbox: inbox, contact: limit_contact, assignee: agent,
                              last_activity_at: Time.current - index.seconds)
      end

      get "#{path}/forward_targets", params: { q: 'Limite busca' }, headers: headers

      expect(response.parsed_body.length).to eq(15)
    end

    it 'reports unknown acceptance when a post-commit enqueue fails for one destination and keeps earlier receipts' do
      second_contact = create(:contact, account: account, name: 'Destino B', phone_number: '+5511988887777')
      second = create(:conversation, account: account, inbox: inbox, contact: second_contact, assignee: agent)
      second_target = { conversation_display_id: second.display_id, contact_id: second_contact.id }
      message
      calls = 0
      allow(SendReplyJob).to receive(:perform_later) do
        calls += 1
        raise ActiveJob::EnqueueError, 'queue down +55 11 98888-7777 Segredo do cliente' if calls == 2

        true
      end
      logs = []
      allow(Rails.logger).to receive(:error) { |entry = nil, &block| logs << (entry || block&.call) }

      send_batch([message.id], [target, second_target])

      expect(response).to have_http_status(:ok)
      expected = [
        { 'contact_id' => contact.id, 'accepted' => 1 },
        { 'contact_id' => second_contact.id, 'accepted' => nil }
      ]
      expect(response.parsed_body['results']).to eq(expected)
      expect(destination.messages.outgoing.count).to eq(1)
      expect(response.body).not_to include('Destino B', '98888', 'Segredo do cliente')
      log = logs.find { |entry| entry.to_s.include?('Message forward failed') }
      expect(log).to include('error=ActiveJob::EnqueueError', "destination_contact_id=#{second_contact.id}")
      expect(log).not_to include('Destino B', '98888', 'Segredo do cliente')
    end
  end

  it 'sends a fresh outgoing message without copying source metadata or accepting arbitrary content' do
    post "#{path}/forward", params: target.merge(content: 'altered', private: true), headers: headers, as: :json

    expect(response).to have_http_status(:created)
    copy = destination.messages.outgoing.sole
    expect(copy).to have_attributes(content: 'Olá!', sender: agent, private: false, source_id: nil)
    expect(copy.content_attributes).not_to include('translations', 'in_reply_to', 'forwarded_message_id')
  end

  it 'keeps generic API bindings eligible without Ryze metadata' do
    contact.update!(identifier: 'legacy-uuid')
    destination.contact_inbox.update!(source_id: 'other-id')
    destination.update!(additional_attributes: { 'whatsapp_jid' => 'legacy-uuid' })

    get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers
    expected = [
      { 'id' => destination.display_id, 'contact_id' => contact.id, 'name' => 'Destino', 'group' => false }
    ]
    expect(response.parsed_body).to eq(expected)

    post "#{path}/forward", params: target, headers: headers, as: :json
    expect(response).to have_http_status(:created)
    expect(destination.messages.outgoing.sole.content).to eq(message.content)
  end

  it 'returns unknown acceptance instead of 500 when a single forward fails after commit' do
    message
    destination
    allow(SendReplyJob).to receive(:perform_later).and_raise(
      ActiveJob::EnqueueError, 'down +55 11 99999-1234 Segredo do cliente'
    )
    logs = []
    allow(Rails.logger).to receive(:error) { |entry = nil, &block| logs << (entry || block&.call) }

    post "#{path}/forward", params: target, headers: headers, as: :json

    expect(response).to have_http_status(:accepted)
    expect(response.parsed_body).to eq('contact_id' => contact.id, 'accepted' => nil)
    expect(destination.messages.outgoing.count).to eq(1)
    expect(response.body).not_to include('Destino', '99999', 'Segredo do cliente')
    log = logs.find { |entry| entry.to_s.include?('Message forward failed') }
    expect(log).to include('error=ActiveJob::EnqueueError')
    expect(log).not_to include('Destino', '99999', 'Segredo do cliente')
  end

  it 'searches redacted Contato labels without exposing hidden phone data' do
    team = create(:team, account: account, hide_contact_phone: true)
    create(:team_member, team: team, user: agent)
    hidden_contact = create(:contact, account: account, name: '+55 11 99999-1234', phone_number: '+5511999991234')
    hidden_binding = create(:contact_inbox, contact: hidden_contact, inbox: inbox)
    hidden_conversation = create(:conversation, account: account, inbox: inbox, contact: hidden_contact,
                                                contact_inbox: hidden_binding, assignee: agent)
    label = "Contato ##{hidden_contact.id}"

    expected = [
      { 'id' => hidden_conversation.display_id, 'contact_id' => hidden_contact.id, 'name' => label, 'group' => false }
    ]
    [label, label.downcase].each do |query|
      get "#{path}/forward_targets", params: { q: query }, headers: headers
      expect(response.parsed_body).to eq(expected)
    end

    ['99999', '5511999991234', '+55 11 99999-1234'].each do |query|
      get "#{path}/forward_targets", params: { q: query }, headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to eq([])
      expect(response.body).not_to include('99999', '999991234', '99999-1234')
    end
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

    it 'rejects a group with divergent identifiers' do
      contact.update!(identifier: '987654321@g.us')

      get "#{path}/forward_targets", params: { q: 'dest' }, headers: headers
      expect(response.parsed_body).to eq([])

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

    it 'preserves the canonical JID and queues Ryze delivery metadata on the first conversation' do
      bridge = create(:user, account: account)
      with_modified_env(
        'RYZE_NATIVE_BRIDGE_USER_ID' => bridge.id.to_s,
        'RYZE_INSTANCE_NAME' => 'psr-test',
        'RYZE_WEBHOOK_SECRET' => 'test-secret',
        'RYZE_EDIT_API_TOKEN' => 'test-token'
      ) do
        post "#{path}/forward", params: target, headers: headers, as: :json

        expect(response).to have_http_status(:created)
        conversation = binding.conversations.sole
        expect(conversation.additional_attributes['whatsapp_jid']).to eq(jid)
        expect(Ryze::OutboundDelivery.configured_pilot?(conversation)).to be(true)
        copy = conversation.messages.outgoing.sole
        expect(copy.additional_attributes['ryze_outbound_delivery']).to include('state' => 'queued')
        expect(Ryze::OutboundDelivery.pending?(copy)).to be(true)
      end
    end

    it 'refuses a new target whose JID is already bound in the inbox' do
      existing_contact = create(:contact, account: account)
      create(:conversation, account: account, inbox: inbox, contact: existing_contact,
                            additional_attributes: { 'whatsapp_jid' => jid })
      post "#{path}/forward", params: target, headers: headers, as: :json
      expect(response).to have_http_status(:not_found)
      expect(binding.conversations).to be_empty
    end

    context 'with a group binding' do
      let(:jid) { '123456789@g.us' }

      it 'identifies the group before confirmation and preserves the group binding' do
        get "#{path}/forward_targets", params: { q: 'Destino' }, headers: headers
        expect(response.parsed_body).to eq([target.stringify_keys.merge('name' => 'Destino', 'group' => true)])
        post "#{path}/forward", params: target, headers: headers, as: :json
        expect(response).to have_http_status(:created)
        conversation = binding.conversations.sole
        expect(conversation.additional_attributes['whatsapp_jid']).to eq(jid)
        expect(Ryze::GroupConversations.group?(conversation)).to be(true)
        expect(conversation.messages.outgoing.sole.content).to eq(message.content)
      end
    end
  end

  context 'with Ryze direct binding validation' do
    let(:direct_jid) { '5511999999999@s.whatsapp.net' }

    around do |example|
      with_modified_env(
        'RYZE_DIRECT_INBOX_ENABLED' => 'true',
        'RYZE_GROUPS_INBOX_ENABLED' => 'true',
        'RYZE_INBOX_ID' => inbox.id.to_s
      ) { example.run }
    end

    def create_direct_target(name:, source_id:, identifier:, whatsapp_jid:)
      target_contact = create(:contact, account: account, name: name, identifier: identifier)
      target_binding = create(:contact_inbox, contact: target_contact, inbox: inbox, source_id: source_id)
      conversation = create(:conversation, account: account, inbox: inbox, contact: target_contact,
                                           contact_inbox: target_binding, assignee: agent,
                                           additional_attributes: whatsapp_jid ? { 'whatsapp_jid' => whatsapp_jid } : {})
      [target_contact, conversation]
    end

    it 'accepts coherent legacy identifiers and canonical JIDs' do
      cases = [
        ['Legado UUID', 'legacy-uuid', nil, direct_jid],
        ['Legado vazio', nil, nil, direct_jid],
        ['Legado dígitos', '5511999999999', '5511999999999', direct_jid],
        ['Legado variante BR', '551199999999', '551199999999', direct_jid],
        ['Legado LID', '123456789', '123456789', '123456789@lid']
      ]

      cases.each do |name, source_id, identifier, jid|
        target_contact, conversation = create_direct_target(name: name, source_id: source_id, identifier: identifier,
                                                            whatsapp_jid: jid)
        get "#{path}/forward_targets", params: { q: name }, headers: headers
        expected = [
          { 'id' => conversation.display_id, 'contact_id' => target_contact.id, 'name' => name, 'group' => false }
        ]
        expect(response.parsed_body).to eq(expected)
      end
    end

    it 'rejects missing, malformed, divergent, or incoherent JIDs' do
      invalid_cases = [
        ['Sem JID', '5511999999991@s.whatsapp.net', '5511999999991@s.whatsapp.net', nil],
        ['UUID no JID', '5511999999992@s.whatsapp.net', '5511999999992@s.whatsapp.net',
         '550e8400-e29b-41d4-a716-446655440000'],
        ['JID malformado', '5511999999993@s.whatsapp.net', '5511999999993@s.whatsapp.net', '99999@evil.net'],
        ['JID divergente', '5511999999994@s.whatsapp.net', '5511999999994@s.whatsapp.net',
         '5511888888888@s.whatsapp.net'],
        ['source_id divergente', '5511888888881@s.whatsapp.net', '5511888888881@s.whatsapp.net', direct_jid],
        ['identificador divergente', direct_jid, '5511888888882@s.whatsapp.net', direct_jid],
        ['dígitos divergentes', '5511888888883', '5511888888883', direct_jid],
        ['domínio divergente', '5511999997777@s.whatsapp.net', '5511999997777@s.whatsapp.net', '5511999997777@lid'],
        ['grupo em direto', '123456789@g.us', '123456789@g.us', direct_jid]
      ]

      invalid_cases.each do |name, source_id, identifier, jid|
        target_contact, conversation = create_direct_target(name: name, source_id: source_id, identifier: identifier,
                                                            whatsapp_jid: jid)
        get "#{path}/forward_targets", params: { q: name }, headers: headers
        expect(response.parsed_body).to eq([]), "expected #{name} to be hidden"

        post "#{path}/forward",
             params: { conversation_display_id: conversation.display_id, contact_id: target_contact.id },
             headers: headers, as: :json
        expect(response).to have_http_status(:unprocessable_entity)
        expect(conversation.messages.outgoing).to be_empty
      end
    end

    it 'finds a valid destination after more than 15 invalid bindings and caps results at 15' do
      16.times do |index|
        divergent_jid = "#{15_550_000_000 + index}@s.whatsapp.net"
        target_contact, conversation = create_direct_target(
          name: "Inválido #{index}", source_id: divergent_jid, identifier: divergent_jid,
          whatsapp_jid: direct_jid
        )
        conversation.update!(last_activity_at: Time.current - index.seconds)
        expect(target_contact).to be_present
      end
      valid_contact, valid_conversation = create_direct_target(
        name: 'Válido final', source_id: direct_jid, identifier: direct_jid, whatsapp_jid: direct_jid
      )

      get "#{path}/forward_targets", params: { q: 'Inválido' }, headers: headers
      expect(response.parsed_body).to eq([])

      get "#{path}/forward_targets", params: { q: 'Válido' }, headers: headers
      expected = [
        { 'id' => valid_conversation.display_id, 'contact_id' => valid_contact.id, 'name' => 'Válido final', 'group' => false }
      ]
      expect(response.parsed_body).to eq(expected)
    end

    it 'skips conversations without a WhatsApp JID in the database instead of paging through them' do
      16.times do |index|
        imported_contact = create(:contact, account: account, name: "Importado #{index}", identifier: "5511888#{index}")
        imported_binding = create(:contact_inbox, contact: imported_contact, inbox: inbox, source_id: imported_contact.identifier)
        create(:conversation, account: account, inbox: inbox, contact: imported_contact, contact_inbox: imported_binding,
                              last_activity_at: Time.current - index.seconds)
      end
      valid_contact, valid_conversation = create_direct_target(
        name: 'Importado válido', source_id: direct_jid, identifier: direct_jid, whatsapp_jid: direct_jid
      )
      valid_conversation.update!(last_activity_at: 1.day.ago)

      batch_queries = []
      counter = lambda do |*, payload|
        batch_queries << payload[:sql] if payload[:sql].include?('ORDER BY "conversations"."last_activity_at" DESC')
      end
      ActiveSupport::Notifications.subscribed(counter, 'sql.active_record') do
        get "#{path}/forward_targets", params: { q: 'Importado' }, headers: headers
      end

      expected = [
        { 'id' => valid_conversation.display_id, 'contact_id' => valid_contact.id, 'name' => 'Importado válido', 'group' => false }
      ]
      expect(response.parsed_body).to eq(expected)
      expect(batch_queries.length).to eq(1)
    end

    it 'keeps offering a group whose conversation has no stored JID' do
      group_jid = '123456789@g.us'
      group_contact, group_conversation = create_direct_target(
        name: 'Grupo sem JID', source_id: group_jid, identifier: group_jid, whatsapp_jid: nil
      )

      get "#{path}/forward_targets", params: { q: 'Grupo sem JID' }, headers: headers

      expected = [
        { 'id' => group_conversation.display_id, 'contact_id' => group_contact.id, 'name' => 'Grupo sem JID', 'group' => true }
      ]
      expect(response.parsed_body).to eq(expected)
    end

    it 'finds a new eligible binding after more than 15 unreachable bindings' do
      16.times do |index|
        invalid_contact = create(:contact, account: account, name: "Novo inválido #{index}",
                                           identifier: "legacy-new-#{index}")
        create(:contact_inbox, contact: invalid_contact, inbox: inbox, source_id: "legacy-new-#{index}")
      end
      valid_contact = create(:contact, account: account, name: 'Novo válido', identifier: direct_jid)
      valid_binding = create(:contact_inbox, contact: valid_contact, inbox: inbox, source_id: direct_jid)

      get "#{path}/forward_targets", params: { q: 'Novo' }, headers: headers
      expected = [
        {
          'contact_inbox_id' => valid_binding.id,
          'contact_id' => valid_contact.id,
          'name' => 'Novo válido',
          'group' => false
        }
      ]
      expect(response.parsed_body).to eq(expected)
    end

    it 'caps new targets at 15 unique eligible bindings' do
      17.times do |index|
        jid = "55119999900#{format('%02d', index)}@s.whatsapp.net"
        target_contact = create(:contact, account: account, name: "Limite novo #{index}", identifier: jid)
        create(:contact_inbox, contact: target_contact, inbox: inbox, source_id: jid)
      end

      get "#{path}/forward_targets", params: { q: 'Limite novo' }, headers: headers

      expect(response.parsed_body.length).to eq(15)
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
