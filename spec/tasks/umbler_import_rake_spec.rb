require 'rails_helper'
require 'rake'
require 'tmpdir'

RSpec.describe UmblerImport do
  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account) }
  let!(:inbox) { channel_api.reload.inbox.tap { |created| created.update!(name: 'Atendimento - Porto Seguro Roteiros') } }

  before do
    Rake::Task['umbler:import_pilot'].reenable
    Rake::Task['umbler:import_bulk'].reenable
    Rake::Task['umbler:rollback_pilot'].reenable
    Rake::Task['umbler:rollback_batch'].reenable
  end

  describe 'umbler:import_pilot' do
    it 'defaults to DRY_RUN=true and prints a masked summary without persisting records' do
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-rk-1/')
        .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' })
        .to_return(body: {
          id: 'chat-rk-1', createdAtUTC: '2026-02-01T10:00:00Z',
          contact: { id: 'c1', name: 'Ana', phoneNumber: '+5573999554433', contactType: 'DirectMessage' }
        }.to_json)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-rk-1/relative-messages/')
        .with(query: hash_including(organizationId: 'org-1'))
        .to_return(body: {
          items: [{ id: 'm1', eventAtUTC: '2026-02-01T10:01:00Z', source: 'Contact', isPrivate: false, messageType: 'Text', content: 'Oi' }]
        }.to_json)

      env = {
        UMBLER_API_TOKEN: 'super-secret-token-value',
        UMBLER_ORGANIZATION_ID: 'org-1',
        CHAT_ID: 'chat-rk-1',
        BATCH_ID: 'rake-batch-1'
      }

      output = capture_stdout do
        with_modified_env(**env) do
          Rake::Task['umbler:import_pilot'].invoke(account.id.to_s, inbox.id.to_s)
        end
      end

      expect(output).to include('[DRY RUN]', 'batch_id=rake-batch-1', 'contact_phone=+5573****4433', 'conversation_status=open')
      expect(output).not_to include('super-secret-token-value', '+5573999554433')
      expect(account.contacts.count).to eq(0)
      expect(account.conversations.count).to eq(0)
    end

    it 'imports open by default with pure-digit identifier and source_id when DRY_RUN=false' do
      stub_simple_chat(chat_id: 'chat-rk-2', phone: '+5567999994559', content: 'Olá')

      env = {
        UMBLER_API_TOKEN: 'super-secret-token-value',
        UMBLER_ORGANIZATION_ID: 'org-1',
        CHAT_ID: 'chat-rk-2',
        BATCH_ID: 'rake-batch-2',
        DRY_RUN: 'false'
      }

      output = capture_stdout do
        with_modified_env(**env) { Rake::Task['umbler:import_pilot'].invoke(account.id.to_s, inbox.id.to_s) }
      end

      expect(output).to include('[APPLIED]', 'conversation_status=open')
      expect(account.contacts.sole).to have_attributes(phone_number: '+5567999994559', identifier: '5567999994559')
      expect(inbox.contact_inboxes.sole).to have_attributes(source_id: '5567999994559')
      expect(account.conversations.sole.status).to eq('open')
    end

    it 'supports CONVERSATION_STATUS=resolved and rejects invalid values' do
      stub_simple_chat(chat_id: 'chat-rk-3', phone: '+5567999994558')

      env = {
        UMBLER_API_TOKEN: 'super-secret-token-value',
        UMBLER_ORGANIZATION_ID: 'org-1',
        CHAT_ID: 'chat-rk-3',
        BATCH_ID: 'rake-batch-3',
        CONVERSATION_STATUS: 'resolved',
        DRY_RUN: 'false'
      }

      output = capture_stdout do
        with_modified_env(**env) { Rake::Task['umbler:import_pilot'].invoke(account.id.to_s, inbox.id.to_s) }
      end

      expect(output).to include('[APPLIED]', 'conversation_status=resolved')
      expect(account.conversations.sole.status).to eq('resolved')

      Rake::Task['umbler:import_pilot'].reenable
      expect do
        with_modified_env(**env, CONVERSATION_STATUS: 'pending') do
          Rake::Task['umbler:import_pilot'].invoke(account.id.to_s, inbox.id.to_s)
        end
      end.to raise_error(ArgumentError, /Invalid conversation_status/)
    end
  end

  describe 'umbler:rollback_pilot' do
    it 'defaults to DRY_RUN=true and deletes the batch when DRY_RUN=false' do
      contact = create(:contact, account: account, phone_number: '+5573999111122',
                                 additional_attributes: { 'umbler_import_batch_id' => 'rake-rb-1' })
      contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5573999111122@s.whatsapp.net')
      conversation = create(:conversation, account: account, inbox: inbox, contact: contact, contact_inbox: contact_inbox,
                                           status: :resolved, additional_attributes: { 'umbler_import_batch_id' => 'rake-rb-1' })

      dry_output = capture_stdout { Rake::Task['umbler:rollback_pilot'].invoke(account.id.to_s, 'rake-rb-1') }
      expect(dry_output).to include('[DRY RUN]', 'conversations_deleted=1', 'contacts_deleted=1')
      expect(Conversation.exists?(conversation.id)).to be(true)

      Rake::Task['umbler:rollback_pilot'].reenable
      applied_output = capture_stdout do
        with_modified_env(DRY_RUN: 'false') { Rake::Task['umbler:rollback_pilot'].invoke(account.id.to_s, 'rake-rb-1') }
      end
      expect(applied_output).to include('[APPLIED]', 'conversations_deleted=1', 'contacts_deleted=1')
      expect(Conversation.exists?(conversation.id)).to be(false)
      expect(Contact.exists?(contact.id)).to be(false)
    end
  end

  describe 'umbler:import_bulk and umbler:rollback_batch' do
    let(:state_dir) { Dir.mktmpdir('umbler-rake-bulk') }
    let(:state_file) { File.join(state_dir, 'bulk-rake.json') }

    after { FileUtils.rm_rf(state_dir) }

    def stub_bulk_channel_and_chat
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/channels/')
        .with(query: { organizationId: 'org-1' })
        .to_return(body: [{ id: 'ch-psr2', name: 'Atendimento PSR 02', state: 'Live', channelType: 'WhatsappBroker' }].to_json)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(query: hash_including('organizationId' => 'org-1', 'Channels.Values' => 'ch-psr2'))
        .to_return(body: {
          page: { totalItems: 1, maxTake: 100 },
          items: [{ id: 'chat-bulk-rk', contact: { phoneNumber: '+5573999554411', contactType: 'DirectMessage' } }]
        }.to_json)
      stub_simple_chat(chat_id: 'chat-bulk-rk', phone: '+5573999554411', content: 'Quero passeio em Caraíva')
    end

    it 'defaults umbler:import_bulk to DRY_RUN=true and applies + rolls back with umbler:rollback_batch' do
      stub_bulk_channel_and_chat
      base_env = {
        UMBLER_API_TOKEN: 'secret-bulk-token-xyz', UMBLER_ORGANIZATION_ID: 'org-1',
        BATCH_ID: 'bulk-rake-01', STATE_FILE: state_file, MIN_FREE_DISK_GB: '0', REQUEST_INTERVAL_MS: '0'
      }

      dry_out = capture_stdout { with_modified_env(**base_env) { Rake::Task['umbler:import_bulk'].invoke(account.id.to_s, inbox.id.to_s) } }
      expect(dry_out).to include('[DRY RUN]', 'status=completed', 'batch_id=bulk-rake-01', 'created=1')
      expect(dry_out).not_to include('secret-bulk-token-xyz', '+5573999554411')
      expect(account.conversations.count).to eq(0)

      Rake::Task['umbler:import_bulk'].reenable
      apply_out = capture_stdout do
        with_modified_env(**base_env, DRY_RUN: 'false') { Rake::Task['umbler:import_bulk'].invoke(account.id.to_s, inbox.id.to_s) }
      end
      expect(apply_out).to include('[APPLIED]', 'status=completed', 'imported=1')
      expect(File.exist?(state_file)).to be(true)

      rb_out = capture_stdout do
        with_modified_env(DRY_RUN: 'false') { Rake::Task['umbler:rollback_batch'].invoke(account.id.to_s, 'bulk-rake-01') }
      end
      expect(rb_out).to include('[APPLIED]', 'messages_deleted=1', 'conversations_deleted=1', 'contacts_deleted=1')
      expect(account.conversations.count).to eq(0)
    end
  end

  def stub_simple_chat(chat_id:, phone:, content: 'Oi')
    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/")
      .with(query: { organizationId: 'org-1', includeMessages: '0', includeMetadata: 'false' })
      .to_return(body: {
        id: chat_id, createdAtUTC: '2026-02-01T10:00:00Z',
        contact: { id: "contact-#{chat_id}", name: "Contato #{chat_id}", phoneNumber: phone, contactType: 'DirectMessage' }
      }.to_json)
    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/relative-messages/")
      .with(query: hash_including(organizationId: 'org-1'))
      .to_return(body: {
        items: [{ id: "msg-#{chat_id}", eventAtUTC: '2026-02-01T10:01:00Z', source: 'Contact', isPrivate: false,
                  messageType: 'Text', content: content }]
      }.to_json)
  end

  def capture_stdout
    original = $stdout
    buffer = StringIO.new
    $stdout = buffer
    yield
    buffer.string
  ensure
    $stdout = original
  end
end
