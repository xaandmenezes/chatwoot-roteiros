require 'rails_helper'

RSpec.describe UmblerImport::SingleChatImporter do
  include ActiveJob::TestHelper

  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account, webhook_url: 'https://ryze-bridge.example.test/webhook') }
  let!(:inbox) do
    channel_api.reload.inbox.tap do |created|
      created.update!(name: 'Atendimento - Porto Seguro Roteiros', enable_auto_assignment: true)
    end
  end

  let(:token) { 'umbler-secret-token' }
  let(:org_id) { 'org-psr' }
  let(:channel_id) { 'ch-whatsapp-1' }
  let(:chat_id) { 'chat-pilot-1' }
  let(:phone) { '+5573999112233' }
  let(:media_host) { 'media.utalk.umbler.com' }
  let(:auth_headers) { { 'Authorization' => "Bearer #{token}", 'Accept' => 'application/json' } }

  let(:full_chat_payload) do
    {
      'id' => chat_id,
      'createdAtUTC' => '2026-02-01T10:00:00.000Z',
      'channel' => { 'id' => channel_id, 'name' => 'Atendimento - Porto Seguro Roteiros', 'channelType' => 'WhatsApp' },
      'contact' => {
        'id' => 'umbler-contact-1',
        'name' => 'Maria Turismo',
        'phoneNumber' => phone,
        'contactType' => 'DirectMessage',
        'createdAtUTC' => '2026-01-20T09:00:00.000Z',
        'tags' => ['tag-vip']
      },
      'tags' => [{ 'id' => 'tag-cotacao', 'name' => 'Cotação Trancoso' }]
    }
  end

  let(:sample_messages) do
    [
      {
        'id' => 'msg-8', 'eventAtUTC' => '2026-02-01T10:20:00.000Z', 'createdAtUTC' => '2026-02-01T10:20:00.000Z',
        'source' => 'External', 'isPrivate' => false, 'messageType' => 'File', 'content' => nil,
        'file' => { 'url' => "https://#{media_host}/broken.pdf", 'contentType' => 'application/pdf', 'originalName' => 'erro.pdf', 'caption' => 'Segue anexo' }
      },
      {
        'id' => 'msg-7', 'eventAtUTC' => '2026-02-01T10:15:00.000Z', 'createdAtUTC' => '2026-02-01T10:15:00.000Z',
        'source' => 'Member', 'isPrivate' => false, 'messageType' => 'File', 'content' => nil,
        'file' => {
          'url' => "https://#{media_host}/huge.pdf", 'contentType' => 'application/pdf',
          'originalName' => 'catalogo-enorme.pdf', 'originalSizeBytes' => 18.megabytes
        }
      },
      {
        'id' => 'msg-6', 'eventAtUTC' => '2026-02-01T10:12:00.000Z', 'createdAtUTC' => '2026-02-01T10:12:00.000Z',
        'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Sticker', 'content' => nil,
        'file' => { 'url' => "https://#{media_host}/sticker.webp", 'contentType' => 'image/webp', 'originalName' => 'fig.webp' }
      },
      {
        'id' => 'msg-5', 'eventAtUTC' => '2026-02-01T10:10:00.000Z', 'createdAtUTC' => '2026-02-01T10:10:00.000Z',
        'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Audio', 'content' => nil,
        'file' => { 'url' => "https://#{media_host}/voice.ogg", 'contentType' => 'audio/ogg', 'originalName' => 'audio.ogg', 'transcription' => 'Quero ir em julho' }
      },
      {
        'id' => 'msg-4', 'eventAtUTC' => '2026-02-01T10:08:00.000Z', 'createdAtUTC' => '2026-02-01T10:08:00.000Z',
        'source' => 'Member', 'isPrivate' => true, 'messageType' => 'Text', 'content' => 'Nota interna: cliente prefere pousada pé na areia'
      },
      {
        'id' => 'msg-3', 'eventAtUTC' => '2026-02-01T10:05:00.000Z', 'createdAtUTC' => '2026-02-01T10:05:00.000Z',
        'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Image', 'content' => nil,
        'file' => { 'url' => "https://#{media_host}/photo.png", 'contentType' => 'image/png', 'originalName' => 'praia.png', 'caption' => 'Essa praia aqui' }
      },
      {
        'id' => 'msg-2', 'eventAtUTC' => '2026-02-01T10:03:00.000Z', 'createdAtUTC' => '2026-02-01T10:03:00.000Z',
        'source' => 'Member', 'isPrivate' => false, 'messageType' => 'Text',
        'content' => 'Texto antigo',
        'inReplyTo' => { 'id' => 'msg-1' },
        'latestEdit' => { 'content' => 'Olá {{contact.name}}! Segue orçamento', 'senderAtUTC' => '2026-02-01T10:04:00.000Z' }
      },
      {
        'id' => 'msg-1', 'eventAtUTC' => '2026-02-01T10:01:00.000Z', 'createdAtUTC' => '2026-02-01T10:01:00.000Z',
        'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Text', 'content' => 'Oi, quero roteiro para Porto Seguro'
      }
    ]
  end

  before do
    clear_enqueued_jobs
    allow(Resolv).to receive(:getaddresses).and_call_original
    allow(Resolv).to receive(:getaddresses).with(media_host).and_return(['93.184.216.34'])
  end

  def stub_full_chat_endpoints(messages: sample_messages)
    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/")
      .with(query: { organizationId: org_id, includeMessages: '0', includeMetadata: 'false' }, headers: auth_headers)
      .to_return(body: full_chat_payload.to_json)

    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/relative-messages/")
      .with(query: hash_including(organizationId: org_id, Direction: 'TakeBefore', IncludeMetadata: 'false'), headers: auth_headers)
      .to_return(body: { messages: messages, hasMessagesBeforeAllowedOrganizationPlan: false }.to_json)

    stub_request(:get, 'https://app-utalk.umbler.com/api/v1/tags/')
      .with(query: { organizationId: org_id, Behavior: 'CountAllAndGetSlice', Skip: '0', Take: '250' }, headers: auth_headers)
      .to_return(body: {
        page: { totalItems: 2 },
        items: [
          { id: 'tag-vip', name: 'Cliente VIP', color: 'Blue', description: 'VIP Umbler' },
          { id: 'tag-cotacao', name: 'Cotação Trancoso', color: 'Green', description: nil }
        ]
      }.to_json)
  end

  def stub_media_endpoints
    png = Rails.root.join('spec/assets/avatar.png').binread
    stub_request(:get, "https://#{media_host}/photo.png").to_return(status: 200, body: png, headers: { 'Content-Type' => 'image/png' })
    stub_request(:get, "https://#{media_host}/voice.ogg").with { |r| !r.headers.key?('Authorization') }.to_return(status: 401, body: '')
    stub_request(:get, "https://#{media_host}/voice.ogg").with(headers: { 'Authorization' => "Bearer #{token}" })
                                                         .to_return(status: 200, body: 'OggS-test-audio', headers: { 'Content-Type' => 'audio/ogg' })
    stub_request(:get, "https://#{media_host}/sticker.webp").to_return(status: 200, body: png, headers: { 'Content-Type' => 'image/webp' })
    stub_request(:get, "https://#{media_host}/broken.pdf").to_return(status: 500, body: 'error')
  end

  describe 'dry run' do
    it 'reads and validates the full chat without writing records, downloading media, or enqueueing jobs' do
      stub_full_chat_endpoints

      result = nil
      expect do
        result = described_class.new(
          account: account, inbox: inbox, token: token, organization_id: org_id, chat_id: chat_id, dry_run: true
        ).perform
      end.to not_change(account.contacts, :count)
        .and not_change(account.conversations, :count)
        .and not_change(account.messages, :count)
        .and not_change(ActiveStorage::Blob, :count)

      expect(result).to have_attributes(
        dry_run: true, conversation_status: 'open', messages_total: 8, messages_imported: 0, media_total: 5, media_exceeds_limit: 1,
        masked_phone: '+5573****2233', contact_labels: ['cliente-vip'], conversation_labels: ['cotação-trancoso']
      )
      expect(UmblerImport::SummaryBuilder.format_import_lines(result, account: account, inbox: inbox).join("\n"))
        .to include('conversation_status=open')
      expect(enqueued_jobs).to be_empty
    end
  end

  describe 'new contact guard and validation' do
    it 'refuses to import when a contact already exists with a Brazilian phone variant' do
      create(:contact, account: account, phone_number: '+557399112233')
      stub_full_chat_endpoints

      expect do
        described_class.new(
          account: account, inbox: inbox, token: token, organization_id: org_id, chat_id: chat_id, dry_run: false
        ).perform
      end.to raise_error(UmblerImport::ChatSelector::ExistingContactError, /already exists/)

      expect(account.conversations.count).to eq(0)
      expect(account.messages.count).to eq(0)
    end

    it 'refuses to import when a contact matches by pure-digit identifier, JID identifier, or inbox source_id' do
      create(:contact, account: account, phone_number: nil, identifier: '5573999112233')
      stub_full_chat_endpoints

      expect do
        described_class.new(
          account: account, inbox: inbox, token: token, organization_id: org_id, chat_id: chat_id, dry_run: false
        ).perform
      end.to raise_error(UmblerImport::ChatSelector::ExistingContactError, /already exists/)
    end

    it 'refuses invalid conversation_status values before making external requests' do
      expect(UmblerImport::RecordWriter.normalize_conversation_status!(:resolved)).to eq('resolved')
      expect(UmblerImport::RecordWriter.normalize_conversation_status!(' OPEN ')).to eq('open')

      %w[pending snoozed].push('', 123, false).each do |invalid_status|
        expect do
          described_class.new(
            account: account, inbox: inbox, token: token, organization_id: org_id,
            chat_id: chat_id, conversation_status: invalid_status, dry_run: true
          ).perform
        end.to raise_error(ArgumentError, /Invalid conversation_status.*open, resolved/)
      end
    end

    it 'refuses to import when chat_id does not belong to an explicitly provided channel_name' do
      stub_full_chat_endpoints

      expect do
        described_class.new(
          account: account, inbox: inbox, token: token, organization_id: org_id,
          chat_id: chat_id, channel_name: 'Outro Canal', dry_run: true
        ).perform
      end.to raise_error(UmblerImport::ChatSelector::InvalidChatError, /does not belong to channel/)
    end

    it 'refuses non-API inboxes' do
      web_inbox = create(:inbox, account: account)

      expect do
        described_class.new(
          account: account, inbox: web_inbox, token: token, organization_id: org_id, chat_id: chat_id, dry_run: true
        ).perform
      end.to raise_error(ArgumentError, /Channel::Api/)
    end
  end

  describe 'selection by channel_name and phone' do
    def stub_channel_and_chat_list(items)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/channels/')
        .with(query: { organizationId: org_id }, headers: auth_headers)
        .to_return(body: { items: [{ id: channel_id, name: 'Atendimento - Porto Seguro Roteiros', channelType: 'WhatsApp' }] }.to_json)

      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(query: hash_including('organizationId' => org_id, 'Channels.Values' => channel_id), headers: auth_headers)
        .to_return(body: { page: { totalItems: items.size }, items: items }.to_json)
    end

    it 'auto-selects a new-contact chat preferring text, media, and private notes over text-only chats' do
      create(:contact, account: account, phone_number: '+5573999000001')
      stub_channel_and_chat_list([
                                   { id: 'chat-existing', contact: { phoneNumber: '+5573999000001', contactType: 'DirectMessage' } },
                                   { id: 'chat-text-only', contact: { phoneNumber: '+5573999000002', contactType: 'DirectMessage' } },
                                   { id: chat_id, contact: { phoneNumber: phone, contactType: 'DirectMessage' } }
                                 ])

      text_only_chat = { id: 'chat-text-only', contact: { id: 'c2', name: 'Text Only', phoneNumber: '+5573999000002', contactType: 'DirectMessage' } }
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-text-only/')
        .with(query: { organizationId: org_id, includeMessages: '0', includeMetadata: 'false' }, headers: auth_headers)
        .to_return(body: text_only_chat.to_json)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-text-only/relative-messages/')
        .with(query: hash_including(organizationId: org_id), headers: auth_headers)
        .to_return(body: { items: [{ id: 't1', eventAtUTC: '2026-02-01T10:00:00Z', source: 'Contact', messageType: 'Text', content: 'Oi' }] }.to_json)

      stub_full_chat_endpoints

      result = described_class.new(
        account: account, inbox: inbox, token: token, organization_id: org_id,
        channel_name: 'Atendimento - Porto Seguro Roteiros', dry_run: true
      ).perform

      expect(result.umbler_chat_id).to eq(chat_id)
      expect(result.selection_mode).to eq(:auto)
    end

    it 'selects a specific chat by Brazilian phone variant' do
      stub_channel_and_chat_list([{ id: chat_id, contact: { phoneNumber: phone, contactType: 'DirectMessage' } }])
      stub_full_chat_endpoints

      result = described_class.new(
        account: account, inbox: inbox, token: token, organization_id: org_id,
        phone: '+557399112233', channel_name: 'Atendimento - Porto Seguro Roteiros', dry_run: true
      ).perform

      expect(result.umbler_chat_id).to eq(chat_id)
      expect(result.selection_mode).to eq(:phone)
    end
  end

  describe 'full pilot import and zero side effects' do
    let(:ryze_env) do
      {
        RYZE_DIRECT_INBOX_ENABLED: 'true',
        RYZE_INBOX_ID: inbox.id.to_s,
        RYZE_INSTANCE_NAME: 'PSR-Direct',
        RYZE_WEBHOOK_SECRET: 'wh-secret',
        RYZE_EDIT_API_TOKEN: 'edit-token',
        RYZE_AUDIO_TRANSCRIPTION_ENABLED: 'true',
        RYZE_AUDIO_TRANSCRIPTION_CONVERSATION_ID: 'all',
        PSR_ATTRIBUTION_ENABLED: 'true'
      }
    end

    def run_full_import(batch_id: 'pilot-batch-001', env: ryze_env, **extra_options)
      with_modified_env(**env) do
        described_class.new(
          account: account, inbox: inbox, token: token, organization_id: org_id,
          chat_id: chat_id, batch_id: batch_id, dry_run: false, **extra_options
        ).perform
      end
    end

    it 'imports contact, conversation, and labels with Ryze parity and zero dispatched events or jobs' do
      create(:webhook, account: account, url: 'https://account-hook.example.test/events')
      clear_enqueued_jobs
      stub_full_chat_endpoints
      stub_media_endpoints

      dispatch_spy = instance_double(Dispatcher)
      allow(Rails.configuration.dispatcher).to receive(:dispatch) { |*args| dispatch_spy.dispatch(*args) }
      allow(dispatch_spy).to receive(:dispatch)

      result = run_full_import

      expect(dispatch_spy).not_to have_received(:dispatch)
      expect(enqueued_jobs).to be_empty
      expect(Ryze::AudioTranscription.count).to eq(0)

      contact = Contact.find(result.contact_id)
      contact_inbox = ContactInbox.find(result.contact_inbox_id)
      conversation = Conversation.find(result.conversation_id)

      expect(contact).to have_attributes(name: 'Maria Turismo', phone_number: phone, identifier: '5573999112233', contact_type: 'lead')
      expect(contact_inbox).to have_attributes(source_id: '5573999112233')
      expect(result).to have_attributes(conversation_status: 'open', contact_labels: ['cliente-vip'])
      expect(conversation).to have_attributes(
        status: 'open', assignee_id: nil, waiting_since: nil,
        created_at: Time.iso8601('2026-02-01T10:00:00Z'),
        last_activity_at: Time.iso8601('2026-02-01T10:20:00Z'),
        first_reply_created_at: Time.iso8601('2026-02-01T10:03:00Z'),
        cached_label_list_array: ['cotação-trancoso']
      )
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'keeps open historical conversations at zero unread across Conversation queries and Psr::CommercialKanbanQuery' do
      admin = create(:user, account: account, role: :administrator)
      stub_full_chat_endpoints
      stub_media_endpoints

      result = run_full_import(batch_id: 'pilot-unread-check')
      conversation = Conversation.find(result.conversation_id)
      kanban = Psr::CommercialKanbanQuery.new(account: account, user: admin).call(inbox_id: inbox.id)
      kanban_row = kanban[:conversations].find { |row| row[:internal_id] == conversation.id }

      expect(conversation.status).to eq('open')
      expect(conversation.unread_messages.count).to eq(0)
      expect(conversation.unread_incoming_messages.count).to eq(0)
      expect(account.conversations.open.with_unread_incoming.where(id: conversation.id)).to be_empty
      expect(kanban_row).to include(status: 'open', unread_count: 0)
      expect(UmblerImport::SummaryBuilder.format_import_lines(result, account: account, inbox: inbox).join("\n"))
        .to include('conversation_status=open')
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'supports explicitly importing with conversation_status: resolved and reports persisted status on idempotent re-runs' do
      stub_full_chat_endpoints
      stub_media_endpoints

      result = run_full_import(batch_id: 'pilot-resolved', conversation_status: 'resolved')
      conversation = Conversation.find(result.conversation_id)

      expect(result.conversation_status).to eq('resolved')
      expect(conversation.status).to eq('resolved')
      expect(UmblerImport::SummaryBuilder.format_import_lines(result, account: account, inbox: inbox).join("\n"))
        .to include('conversation_status=resolved')

      rerun = run_full_import(batch_id: 'pilot-resolved', require_new_contact: false, conversation_status: 'open')
      expect(rerun.conversation_status).to eq('resolved')
      expect(conversation.reload.status).to eq('resolved')
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'excludes dormant open historical imports from Conversations::ResolutionJob until a live message arrives' do
      account.update!(auto_resolve_after: 10, auto_resolve_message: 'Conversa encerrada automaticamente')
      stub_full_chat_endpoints
      stub_media_endpoints

      result = run_full_import(batch_id: 'pilot-no-autoresolve')
      conversation = Conversation.find(result.conversation_id)

      create(:message, account: account, inbox: inbox, conversation: conversation,
                       message_type: :activity, content: 'Etiqueta adicionada')
      Conversations::ResolutionJob.perform_now(account: account)
      expect(conversation.reload.status).to eq('open')
      expect(conversation.messages.where(message_type: :template)).to be_empty

      create(:message, account: account, inbox: inbox, conversation: conversation, sender: conversation.contact,
                       message_type: :incoming, content: 'Oi ao vivo', created_at: 20.minutes.ago)
      conversation.update_columns(last_activity_at: 20.minutes.ago) # rubocop:disable Rails/SkipsModelValidations

      Conversations::ResolutionJob.perform_now(account: account)
      expect(conversation.reload.status).to eq('resolved')
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'excludes dormant open historical imports from PilotAssignmentService and AssignmentService until a live message arrives' do
      agent = create(:user, account: account, role: :agent)
      create(:inbox_member, inbox: inbox, user: agent)
      allow(OnlineStatusTracker).to receive(:get_available_users).and_return({ agent.id.to_s => 'online' })

      stub_full_chat_endpoints
      stub_media_endpoints
      result = run_full_import(batch_id: 'pilot-no-autoassign')
      conversation = Conversation.find(result.conversation_id)

      pilot_env = { PSR_RANDOM_ASSIGNMENT_INBOX_ID: inbox.id.to_s, PSR_RANDOM_ASSIGNMENT_START_AT: '2026-01-01T00:00:00Z' }
      with_modified_env(**pilot_env) do
        expect(AutoAssignment::PilotAssignmentService.new(inbox: inbox).perform_bulk_assignment).to eq(0)
        expect(conversation.reload.assignee_id).to be_nil

        create(:message, account: account, inbox: inbox, conversation: conversation, sender: conversation.contact,
                         message_type: :incoming, content: 'Chegou mensagem ao vivo')
        expect(AutoAssignment::PilotAssignmentService.new(inbox: inbox).perform_bulk_assignment).to eq(1)
        expect(conversation.reload.assignee_id).to eq(agent.id)
      end
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'excludes dormant open historical imports from Assignment V2 bulk assignment even with recent last_activity_at' do
      account.enable_features!('assignment_v2')
      create(:inbox_assignment_policy, inbox: inbox, assignment_policy: create(:assignment_policy, account: account, enabled: true))
      inbox.reload
      agent = create(:user, account: account, role: :agent, availability: :online)
      create(:inbox_member, inbox: inbox, user: agent)
      allow(OnlineStatusTracker).to receive(:get_available_users).and_return({ agent.id.to_s => 'online' })

      stub_full_chat_endpoints
      stub_media_endpoints
      result = run_full_import(batch_id: 'pilot-no-v2-assign')
      conversation = Conversation.find(result.conversation_id)
      conversation.update_columns(last_activity_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations

      expect(AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment).to eq(0)
      expect(conversation.reload.assignee_id).to be_nil

      create(:message, account: account, inbox: inbox, conversation: conversation, sender: conversation.contact,
                       message_type: :incoming, content: 'Mensagem ao vivo V2')
      expect(AutoAssignment::AssignmentService.new(inbox: inbox).perform_bulk_assignment).to eq(1)
      expect(conversation.reload.assignee_id).to eq(agent.id)
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'keeps conversation compatible with Ryze::ConversationResolver without causing SoleRecordExceeded' do
      stub_full_chat_endpoints
      stub_media_endpoints
      result = run_full_import
      contact = Contact.find(result.contact_id)
      contact_inbox = ContactInbox.find(result.contact_inbox_id)
      conversation = Conversation.find(result.conversation_id)

      expect(conversation.additional_attributes).to include('umbler_historical_import' => true, 'umbler_import_batch_id' => 'pilot-batch-001')
      expect(conversation.additional_attributes).not_to have_key('whatsapp_jid')

      resolved = Ryze::ConversationResolver.new(inbox: inbox, chat_ids: ['5573999112233@s.whatsapp.net']).resolve
      expect(resolved.contact).to eq(contact)
      expect(resolved.conversation).to eq(conversation)

      with_modified_env(**ryze_env) do
        live = create(
          :conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                         status: :open, additional_attributes: { 'whatsapp_jid' => '5573999112233@s.whatsapp.net' }
        )
        expect(Ryze::OutgoingEditEligibility.matching_direct_conversation(inbox, ['5573999112233@s.whatsapp.net'])).to eq(live)
      end
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'persists chronological messages, literal Liquid text, replies, private notes, media, and fallbacks' do
      stub_full_chat_endpoints
      stub_media_endpoints
      result = run_full_import
      contact = Contact.find(result.contact_id)
      messages = Conversation.find(result.conversation_id).messages.reorder(:created_at, :id).to_a

      expect(messages.map(&:source_id)).to eq((1..8).map { |n| "umbler:msg-#{n}" })
      expect(messages).to all(be_historical_import)
      expect(messages[0]).to have_attributes(message_type: 'incoming', sender: contact, status: 'sent', private: false)
      expect(messages[1]).to have_attributes(
        message_type: 'outgoing', sender: nil, status: 'delivered',
        content: 'Olá {{contact.name}}! Segue orçamento', processed_message_content: 'Olá {{contact.name}}! Segue orçamento'
      )
      expect(messages[1].content_attributes).to include('external_echo' => true, 'in_reply_to' => messages[0].id, 'edited' => true)
      expect(messages[3]).to have_attributes(message_type: 'outgoing', private: true, sender: nil, status: 'sent')
      expect(messages[3].content_attributes['external_echo']).to be_nil
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'renders placeholders for Location, Contact, and failed audio with Umbler transcription' do
      special_messages = [
        { 'id' => 'sp-3', 'eventAtUTC' => '2026-02-01T10:03:00Z', 'source' => 'Contact', 'isPrivate' => false,
          'messageType' => 'Audio', 'file' => { 'url' => "https://#{media_host}/broken-audio.ogg", 'failDownload' => true,
                                                'originalName' => 'recado.ogg', 'transcription' => 'Chego sábado' } },
        { 'id' => 'sp-2', 'eventAtUTC' => '2026-02-01T10:02:00Z', 'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Contact' },
        { 'id' => 'sp-1', 'eventAtUTC' => '2026-02-01T10:01:00Z', 'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Location',
          'location' => { 'name' => 'Praia de Taperapuã', 'address' => 'Porto Seguro - BA', 'latitude' => '-16.38', 'longitude' => '-39.04' } }
      ]
      stub_full_chat_endpoints(messages: special_messages)

      result = run_full_import(batch_id: 'pilot-special')
      messages = Conversation.find(result.conversation_id).messages.reorder(:created_at, :id).to_a

      expect(messages[0].content).to eq('[Localização compartilhada: Praia de Taperapuã — Porto Seguro - BA — -16.38, -39.04]')
      expect(messages[1].content).to eq('[Contato compartilhado]')
      expect(messages[2].content).to include('recado.ogg', 'Transcrição Umbler: Chego sábado')
    end

    it 'attaches downloaded media, sets audio transcription meta, and writes placeholders for oversized or failed files' do
      stub_full_chat_endpoints
      stub_media_endpoints
      result = run_full_import(env: ryze_env.merge(RYZE_AUDIO_TRANSCRIPTION_ENABLED: 'false'))
      messages = Conversation.find(result.conversation_id).messages.reorder(:created_at, :id).to_a

      expect(enqueued_jobs).to be_empty
      expect(messages[2].attachments.sole).to have_attributes(file_type: 'image')
      expect(messages[2].attachments.sole.file).to be_attached
      expect(messages[4].attachments.sole).to have_attributes(file_type: 'audio', meta: { 'transcribed_text' => 'Quero ir em julho' })
      expect(messages[5]).to be_sticker
      expect(messages[6].content).to include('catalogo-enorme.pdf', '18.0 MB', '15.0 MB')
      expect(messages[7].content).to include('Segue anexo', 'erro.pdf')
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'is idempotent when re-run with require_new_contact: false and only imports genuinely new messages' do
      stub_full_chat_endpoints
      stub_media_endpoints

      first = described_class.new(
        account: account, inbox: inbox, token: token, organization_id: org_id,
        chat_id: chat_id, batch_id: 'pilot-idem', dry_run: false
      ).perform

      extra_message = {
        'id' => 'msg-9', 'eventAtUTC' => '2026-02-01T10:25:00.000Z', 'createdAtUTC' => '2026-02-01T10:25:00.000Z',
        'source' => 'Contact', 'isPrivate' => false, 'messageType' => 'Text', 'content' => 'Obrigado!'
      }
      stub_full_chat_endpoints(messages: [extra_message] + sample_messages)

      second = described_class.new(
        account: account, inbox: inbox, token: token, organization_id: org_id,
        chat_id: chat_id, batch_id: 'pilot-idem', require_new_contact: false, dry_run: false
      ).perform

      expect(first.messages_imported).to eq(8)
      expect(second.messages_imported).to eq(1)
      expect(second.messages_deduped).to eq(8)
      expect(second.conversation_id).to eq(first.conversation_id)
      expect(account.contacts.count).to eq(1)
      expect(account.conversations.count).to eq(1)
      expect(account.messages.count).to eq(9)
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'does not trigger Enterprise ConversationMonitors work items when available' do
      skip 'Enterprise ConversationMonitors not loaded' unless defined?(ConversationMonitors::WorkItem)

      stub_full_chat_endpoints
      stub_media_endpoints

      run_full_import(batch_id: 'pilot-ent')

      expect(ConversationMonitors::WorkItem.count).to eq(0)
      expect(enqueued_jobs).to be_empty
    ensure
      ActiveStorage::Blob.find_each(&:purge)
    end

    it 'converts Contact RecordNotUnique identifier races into ExistingContactError when require_new_contact is true' do
      stub_full_chat_endpoints
      stub_media_endpoints
      allow(Contact).to receive(:insert_all!).and_raise(ActiveRecord::RecordNotUnique, 'uniq_identifier_per_account_contact')

      expect { run_full_import(batch_id: 'pilot-contact-race') }.to raise_error(UmblerImport::ChatSelector::ExistingContactError, /already exists/)
      expect(account.contacts.count).to eq(0)
      expect(ActiveStorage::Blob.count).to eq(0)
    end

    it 're-raises Contact RecordNotUnique when require_new_contact is false and still purges uploaded blobs' do
      stub_full_chat_endpoints
      stub_media_endpoints
      allow(Contact).to receive(:insert_all!).and_raise(ActiveRecord::RecordNotUnique, 'uniq_identifier_per_account_contact')

      expect { run_full_import(batch_id: 'pilot-contact-race-reuse', require_new_contact: false) }
        .to raise_error(ActiveRecord::RecordNotUnique)
      expect(account.contacts.count).to eq(0)
      expect(ActiveStorage::Blob.count).to eq(0)
    end

    it 'converts ContactInbox RecordNotUnique races into ExistingContactError and purges uploaded blobs' do
      stub_full_chat_endpoints
      stub_media_endpoints
      allow(ContactInbox).to receive(:insert_all!).and_raise(ActiveRecord::RecordNotUnique, 'duplicate source_id')

      expect { run_full_import(batch_id: 'pilot-race') }.to raise_error(UmblerImport::ChatSelector::ExistingContactError)
      expect(account.contacts.count).to eq(0)
      expect(ActiveStorage::Blob.count).to eq(0)
    end

    it 'purges uploaded blobs if database persistence raises mid-transaction' do
      stub_full_chat_endpoints
      stub_media_endpoints
      allow(Conversation).to receive(:insert_all!).and_raise(ActiveRecord::StatementInvalid, 'simulated db error')

      expect { run_full_import(batch_id: 'pilot-fail') }.to raise_error(ActiveRecord::StatementInvalid)

      expect(account.contacts.count).to eq(0)
      expect(account.conversations.count).to eq(0)
      expect(ActiveStorage::Blob.count).to eq(0)
    end
  end
end
