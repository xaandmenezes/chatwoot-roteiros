require 'rails_helper'
require 'rake'

RSpec.describe UmblerImport do
  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account) }
  let!(:inbox) { channel_api.reload.inbox.tap { |created| created.update!(name: 'Atendimento - Porto Seguro Roteiros') } }

  before do
    Rake::Task['umbler:import_pilot'].reenable
    Rake::Task['umbler:rollback_pilot'].reenable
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
