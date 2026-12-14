require 'rails_helper'
require 'tmpdir'

RSpec.describe UmblerImport::BulkImporter do
  include ActiveJob::TestHelper

  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account, webhook_url: 'https://ryze-bridge.example.test/webhook') }
  let!(:inbox) do
    channel_api.reload.inbox.tap do |created|
      created.update!(name: 'Atendimento - Porto Seguro Roteiros', enable_auto_assignment: true)
    end
  end

  let(:token) { 'umbler-bulk-secret-token' }
  let(:org_id) { 'org-psr' }
  let(:media_host) { 'media.utalk.umbler.com' }
  let(:state_dir) { Dir.mktmpdir('umbler-bulk-spec') }
  let(:state_file) { File.join(state_dir, 'bulk-state.json') }
  let(:healthy_disk) { UmblerImport::DiskGuard.new(min_free_gb: 20.0, path: state_dir, free_bytes_reader: ->(_p) { 80.gigabytes }) }
  let(:output_io) { StringIO.new }

  def ch_psr2
    { 'id' => 'ch-psr-02', 'name' => 'Atendimento PSR 02', 'state' => 'Live', 'channelType' => 'WhatsappBroker' }
  end

  def ch_psr3
    { 'id' => 'ch-psr-03', 'name' => 'Atendimento PSR 03', 'state' => 'Live', 'channelType' => 'WhatsappApi' }
  end

  def ch_welcomer
    { 'id' => 'ch-welcome', 'name' => 'Boas Vindas', 'state' => 'Live', 'channelType' => 'Welcomer' }
  end

  def ch_deleted
    { 'id' => 'ch-del', 'name' => 'Antigo', 'state' => 'Deleted', 'channelType' => 'WhatsappBroker' }
  end

  before do
    clear_enqueued_jobs
    allow(Resolv).to receive(:getaddresses).and_call_original
    allow(Resolv).to receive(:getaddresses).with(media_host).and_return(['93.184.216.34'])
  end

  after do
    FileUtils.rm_rf(state_dir)
    ActiveStorage::Blob.find_each(&:purge)
  end

  def stub_channels(list)
    stub_request(:get, 'https://app-utalk.umbler.com/api/v1/channels/')
      .with(query: { organizationId: org_id })
      .to_return(body: list.to_json)
  end

  def stub_chats_page(channel_id:, items:, skip: 0, total: items.size, max_take: 100)
    stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
      .with(query: hash_including('organizationId' => org_id, 'Channels.Values' => channel_id, 'Skip' => skip.to_s))
      .to_return(body: { page: { totalItems: total, maxTake: max_take }, items: items }.to_json)
  end

  def stub_chat_detail(chat_id:, phone:, channel:, created_at: '2026-08-01T10:00:00Z', messages: [])
    payload = {
      id: chat_id, createdAtUTC: created_at, channel: channel,
      contact: { id: "c-#{chat_id}", name: "Cliente #{chat_id}", phoneNumber: phone, contactType: 'DirectMessage' }
    }
    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/")
      .with(query: { organizationId: org_id, includeMessages: '0', includeMetadata: 'false' })
      .to_return(body: payload.to_json)
    stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{chat_id}/relative-messages/")
      .with(query: hash_including(organizationId: org_id))
      .to_return(body: { items: messages }.to_json)
  end

  def build_importer(**overrides)
    described_class.new(
      account: account, inbox: inbox, token: token, organization_id: org_id,
      since_at: '2026-06-14T00:00:00Z', batch_id: 'bulk-spec-1', state_file: state_file,
      disk_guard: healthy_disk, request_interval_ms: 0, sleeper: ->(_) {}, output: output_io,
      **overrides
    )
  end

  describe 'channel discovery, pagination, filtering, and validation' do
    it 'auto-selects Live non-Welcomer channels, respects maxTake, skips groups, and writes zero records in dry_run' do
      stub_channels([ch_welcomer, ch_deleted, ch_psr2, ch_psr3])
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 0, total: 2, max_take: 1,
        items: [{ id: 'chat-group', contact: { phoneNumber: '120363000@g.us', contactType: 'Group' } }]
      )
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 1, total: 2, max_take: 1,
        items: [{ id: 'chat-a', contact: { phoneNumber: '+5573999110001', contactType: 'DirectMessage' } }]
      )
      stub_chats_page(
        channel_id: 'ch-psr-03', skip: 0, total: 1, max_take: 100,
        items: [{ id: 'chat-b', contact: { phoneNumber: '+5573999110002', contactType: 'DirectMessage' } }]
      )
      stub_chat_detail(
        chat_id: 'chat-a', phone: '+5573999110001', channel: ch_psr2,
        messages: [{ id: 'm-a1', eventAtUTC: '2026-08-01T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Oi A' }]
      )
      stub_chat_detail(
        chat_id: 'chat-b', phone: '+5573999110002', channel: ch_psr3,
        messages: [{ id: 'm-b1', eventAtUTC: '2026-08-02T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Oi B' }]
      )

      result = build_importer(page_size: 250, dry_run: true).perform

      expect(result.channels.map { |ch| ch['id'] }).to eq(%w[ch-psr-02 ch-psr-03])
      expect(result.stats).to include('chats_created' => 2, 'chats_skipped_group' => 1, 'messages_total' => 2, 'messages_imported' => 0)
      expect(WebMock).to have_requested(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
        .with(query: hash_including('Channels.Values' => 'ch-psr-02', 'Skip' => '1', 'Take' => '1'))
      expect(account.conversations.count).to eq(0)
      expect(File.exist?(state_file)).to be(false)
      expect(enqueued_jobs).to be_empty
    end

    it 'supports created filter_mode, explicit until_at filtering, and skip_media fallbacks' do
      stub_channels([ch_psr2])
      created_req = stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/')
                    .with(query: hash_including(
                      'Channels.Values' => 'ch-psr-02', 'ChatOrderBy' => 'CreatedAtUTC',
                      'DateStartCreatedAtUTC' => '2026-06-14T00:00:00Z', 'DateEndCreatedAtUTC' => '2026-10-01T00:00:00Z'
                    ))
                    .to_return(body: {
                      page: { totalItems: 2, maxTake: 100 },
                      items: [
                        { id: 'chat-after', createdAtUTC: '2026-11-01T00:00:00Z',
                          contact: { phoneNumber: '+5573999220001', contactType: 'DirectMessage' } },
                        { id: 'chat-media', createdAtUTC: '2026-09-01T10:00:00Z',
                          contact: { phoneNumber: '+5573999220002', contactType: 'DirectMessage' } }
                      ]
                    }.to_json)
      stub_chat_detail(
        chat_id: 'chat-media', phone: '+5573999220002', channel: ch_psr2, created_at: '2026-09-01T10:00:00Z',
        messages: [{
          id: 'm-img', eventAtUTC: '2026-09-01T10:05:00Z', source: 'Contact', messageType: 'Image',
          file: { url: "https://#{media_host}/beach.png", contentType: 'image/png', originalName: 'praia.png' }
        }]
      )

      result = build_importer(filter_mode: 'created', until_at: '2026-10-01T00:00:00Z', skip_media: true, dry_run: false).perform

      expect(created_req).to have_been_requested.once
      expect(result.stats).to include('chats_created' => 1, 'chats_skipped_out_of_window' => 1, 'media_downloaded' => 0, 'media_fallback' => 1)
      expect(account.messages.sole.content).to include('praia.png', 'SKIP_MEDIA')
      expect(WebMock).not_to have_requested(:get, "https://#{media_host}/beach.png")
    end

    it 'rejects invalid configuration visibly before calling the API' do
      web_inbox = create(:inbox, account: account)

      expect { described_class.new(account: account, inbox: web_inbox, token: token, organization_id: org_id).perform }
        .to raise_error(ArgumentError, /Channel::Api/)
      expect { build_importer(ryze_cutoff_at: '2026-11-23T00:00:00Z').perform }
        .to raise_error(ArgumentError, /RYZE_OVERLAP_CHANNEL_IDS is required/)
      expect { build_importer(since_at: '2026-12-01T00:00:00Z', until_at: '2026-11-01T00:00:00Z').perform }
        .to raise_error(ArgumentError, /until_at must be after since_at/)
      expect { build_importer(filter_mode: 'invalid').perform }
        .to raise_error(ArgumentError, /Invalid filter_mode/)
    end
  end

  describe 'Ryze overlap prevention, merging, and zero side effects' do
    let(:agent) { create(:user, account: account, role: :agent) }
    let(:live_created_at) { Time.iso8601('2026-11-25T10:00:00Z') }
    let(:live_activity_at) { Time.iso8601('2026-12-10T15:00:00Z') }

    def create_live_ryze_conversation(phone: '+5573999112233')
      digits = phone.delete_prefix('+')
      contact = create(:contact, account: account, name: 'Maria Live', phone_number: phone, identifier: digits)
      ci = create(:contact_inbox, contact: contact, inbox: inbox, source_id: digits)
      conv = create(
        :conversation, account: account, inbox: inbox, contact: contact, contact_inbox: ci,
                       status: :open, assignee: agent, agent_last_seen_at: nil,
                       created_at: live_created_at, last_activity_at: live_activity_at,
                       additional_attributes: { 'whatsapp_jid' => "#{digits}@s.whatsapp.net" }
      )
      live_msg = create(
        :message, account: account, inbox: inbox, conversation: conv, sender: contact,
                  message_type: :incoming, content: 'Oi ao vivo via Ryze', created_at: live_created_at
      )
      conv.update_columns(created_at: live_created_at, last_activity_at: live_activity_at) # rubocop:disable Rails/SkipsModelValidations
      { contact: contact, contact_inbox: ci, conversation: conv, live_message: live_msg }
    end

    it 'imports only messages strictly before earliest non-Umbler message on overlap channel and preserves live state' do
      live = create_live_ryze_conversation
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-ov', contact: { phoneNumber: '+5573999112233', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-ov', phone: '+5573999112233', channel: ch_psr2, created_at: '2026-09-01T10:00:00Z',
        messages: [
          { id: 'u-post', eventAtUTC: '2026-11-25T10:00:00Z', source: 'Contact', messageType: 'Text', content: 'Duplicata exata no cutoff' },
          { id: 'u-after', eventAtUTC: '2026-12-01T12:00:00Z', source: 'Member', messageType: 'Text', content: 'Duplicata pós-Ryze' },
          { id: 'u-pre2', eventAtUTC: '2026-11-24T23:59:59Z', source: 'Member', messageType: 'Text', content: 'Resposta antes Ryze' },
          { id: 'u-pre1', eventAtUTC: '2026-09-01T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Primeira msg Umbler' }
        ]
      )
      clear_enqueued_jobs
      dispatch_spy = instance_double(Dispatcher)
      allow(Rails.configuration.dispatcher).to receive(:dispatch) { |*args| dispatch_spy.dispatch(*args) }
      allow(dispatch_spy).to receive(:dispatch)

      result = build_importer(ryze_overlap_channel_ids: ['ch-psr-02'], dry_run: false).perform

      expect(result.stats).to include('chats_merged' => 1, 'messages_imported' => 2, 'messages_skipped_ryze_overlap' => 2)
      expect(live[:conversation].reload).to have_attributes(
        status: 'open', assignee_id: agent.id, created_at: live_created_at, last_activity_at: live_activity_at
      )
      expect(live[:conversation].additional_attributes).to include(
        'whatsapp_jid' => '5573999112233@s.whatsapp.net', 'umbler_imported_chat_ids' => ['chat-ov'], 'umbler_import_batch_ids' => ['bulk-spec-1']
      )
      expect(live[:conversation].additional_attributes).not_to have_key('umbler_historical_import')
      expect(inbox.contact_inboxes.count).to eq(1)
      expect(dispatch_spy).not_to have_received(:dispatch)
      expect(enqueued_jobs).to be_empty
    end

    it 'keeps MessageFinder, unread count, Recap scopes, and Ryze::ConversationResolver coherent after merging into live conversation' do
      live = create_live_ryze_conversation
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-coh', contact: { phoneNumber: '+5573999112233', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-coh', phone: '+5573999112233', channel: ch_psr2, created_at: '2026-09-01T10:00:00Z',
        messages: [
          { id: 'u-old-2', eventAtUTC: '2026-10-10T10:00:00Z', source: 'Member', messageType: 'Text', content: 'Histórico consultor' },
          { id: 'u-old-1', eventAtUTC: '2026-09-01T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Histórico cliente' }
        ]
      )

      build_importer(ryze_overlap_channel_ids: ['ch-psr-02'], dry_run: false).perform
      conv = live[:conversation].reload

      latest = MessageFinder.new(conv, {}).perform.to_a
      older = MessageFinder.new(conv, { before: live[:live_message].id }).perform.to_a
      transcript = Psr::Ai::MessageContent.transcript_entries(conv)
      delta = Psr::Ai::MessageContent.delta_messages_scope(conv, after_message_id: live[:live_message].id).to_a

      expect(latest.map(&:content)).to eq(['Histórico cliente', 'Histórico consultor', 'Oi ao vivo via Ryze'])
      expect(older.map(&:content)).to eq(['Histórico cliente', 'Histórico consultor'])
      expect(conv.unread_messages.count).to eq(1)
      expect(delta).to be_empty
      expect(transcript.map { |entry| entry[:content] }).to eq(['Histórico cliente', 'Histórico consultor', 'Oi ao vivo via Ryze'])
      expect(Ryze::ConversationResolver.new(inbox: inbox, chat_ids: ['5573999112233@s.whatsapp.net']).resolve.conversation).to eq(conv)
    end

    it 'applies explicit RYZE_CUTOFF_AT on overlap channel even when no live Chatwoot conversation exists yet' do
      stub_channels([ch_psr2])
      stub_chats_page(
        channel_id: 'ch-psr-02',
        items: [
          { id: 'chat-post-only', contact: { phoneNumber: '+5573999330001', contactType: 'DirectMessage' } },
          { id: 'chat-split', contact: { phoneNumber: '+5573999330002', contactType: 'DirectMessage' } }
        ]
      )
      stub_chat_detail(
        chat_id: 'chat-post-only', phone: '+5573999330001', channel: ch_psr2, created_at: '2026-11-24T10:00:00Z',
        messages: [{ id: 'po-1', eventAtUTC: '2026-11-24T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Só pós-Ryze' }]
      )
      stub_chat_detail(
        chat_id: 'chat-split', phone: '+5573999330002', channel: ch_psr2, created_at: '2026-11-20T10:00:00Z',
        messages: [
          { id: 'sp-after', eventAtUTC: '2026-11-25T10:00:00Z', source: 'Contact', messageType: 'Text', content: 'Depois do corte' },
          { id: 'sp-before', eventAtUTC: '2026-11-20T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Antes do corte' }
        ]
      )

      result = build_importer(
        ryze_overlap_channel_ids: ['ch-psr-02'], ryze_cutoff_at: '2026-11-23T00:00:00Z', dry_run: false
      ).perform

      expect(result.stats).to include('chats_created' => 1, 'chats_skipped_ryze_overlap' => 1, 'messages_imported' => 1,
                                      'messages_skipped_ryze_overlap' => 2)
      expect(account.conversations.count).to eq(1)
      expect(account.messages.sole.source_id).to eq('umbler:sp-before')
    end

    it 'does not truncate non-overlap channels while merging into an existing live conversation' do
      live = create_live_ryze_conversation
      stub_channels([ch_psr2, ch_psr3])
      stub_chats_page(channel_id: 'ch-psr-03', items: [{ id: 'chat-psr3', contact: { phoneNumber: '+5573999112233', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-psr3', phone: '+5573999112233', channel: ch_psr3, created_at: '2026-12-05T10:00:00Z',
        messages: [{ id: 'p3-1', eventAtUTC: '2026-12-05T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Msg no canal PSR 03' }]
      )

      result = build_importer(channel_ids: ['ch-psr-03'], ryze_overlap_channel_ids: ['ch-psr-02'], dry_run: false).perform

      expect(result.stats).to include('chats_merged' => 1, 'messages_imported' => 1, 'messages_skipped_ryze_overlap' => 0)
      expect(live[:conversation].reload.last_activity_at).to eq(live_activity_at)
      expect(live[:conversation].messages.pluck(:source_id)).to include('umbler:p3-1')
    end

    it 'enforces stricter RYZE_CUTOFF_AT, webhook skew buffer, resolved Ryze conversations, and preserves live labels' do
      live = create_live_ryze_conversation
      live[:conversation].update_columns(status: Conversation.statuses['resolved'], cached_label_list: 'etiqueta-viva') # rubocop:disable Rails/SkipsModelValidations
      stub_channels([ch_psr2])
      stub_chats_page(
        channel_id: 'ch-psr-02',
        items: [{ id: 'chat-strict', contact: { phoneNumber: '+5573999112233', contactType: 'DirectMessage' } }]
      )
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-strict/')
        .with(query: { organizationId: org_id, includeMessages: '0', includeMetadata: 'false' })
        .to_return(body: {
          id: 'chat-strict', createdAtUTC: '2026-11-20T10:00:00Z', channel: ch_psr2,
          contact: { id: 'c-s', name: 'Maria', phoneNumber: '+5573999112233', contactType: 'DirectMessage', tags: [{ name: 'Tag Umbler' }] },
          tags: [{ name: 'Tag Chat Umbler' }]
        }.to_json)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/chats/chat-strict/relative-messages/')
        .with(query: hash_including(organizationId: org_id))
        .to_return(body: {
          items: [
            { id: 'skew-dup', eventAtUTC: '2026-11-25T09:59:58Z', source: 'Contact', messageType: 'Text', content: 'Dentro do buffer de skew' },
            { id: 'mid-gap', eventAtUTC: '2026-11-24T10:00:00Z', source: 'Contact', messageType: 'Text', content: 'Após RYZE_CUTOFF_AT' },
            { id: 'pre-cut', eventAtUTC: '2026-11-20T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Antes do corte' }
          ]
        }.to_json)
      stub_request(:get, 'https://app-utalk.umbler.com/api/v1/tags/')
        .with(query: hash_including(organizationId: org_id))
        .to_return(body: { page: { totalItems: 0 }, items: [] }.to_json)

      result = build_importer(
        ryze_overlap_channel_ids: ['ch-psr-02'], ryze_cutoff_at: '2026-11-23T00:00:00Z', dry_run: false
      ).perform

      expect(result.stats).to include('messages_imported' => 1, 'messages_skipped_ryze_overlap' => 2)
      expect(account.messages.where(source_id: 'umbler:pre-cut')).to exist
      expect(account.messages.where(source_id: %w[umbler:skew-dup umbler:mid-gap])).to be_empty
      expect(live[:contact].reload.taggings).to be_empty
      expect(live[:conversation].reload.cached_label_list).to eq('etiqueta-viva')
    end

    it 'blocks boundary duplicates via 5-second webhook skew buffer even without explicit RYZE_CUTOFF_AT' do
      live = create_live_ryze_conversation
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-skew', contact: { phoneNumber: '+5573999112233', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-skew', phone: '+5573999112233', channel: ch_psr2, created_at: '2026-11-20T10:00:00Z',
        messages: [
          { id: 'u-2s-before', eventAtUTC: '2026-11-25T09:59:58Z', source: 'Contact', messageType: 'Text', content: 'Mesma msg com latência 2s' },
          { id: 'u-earlier', eventAtUTC: '2026-11-25T09:50:00Z', source: 'Contact', messageType: 'Text', content: 'Msg realmente anterior' }
        ]
      )

      result = build_importer(ryze_overlap_channel_ids: ['ch-psr-02'], dry_run: false).perform

      expect(result.stats).to include('messages_imported' => 1, 'messages_skipped_ryze_overlap' => 1)
      expect(live[:conversation].messages.pluck(:source_id)).to include('umbler:u-earlier')
      expect(live[:conversation].messages.pluck(:source_id)).not_to include('umbler:u-2s-before')
    end

    it 'rejects unknown RYZE_OVERLAP_CHANNEL_IDS (such as channel names or typos) before importing' do
      stub_channels([ch_psr2])

      expect { build_importer(ryze_overlap_channel_ids: ['Atendimento PSR 02']).perform }
        .to raise_error(ArgumentError, /Unknown RYZE_OVERLAP_CHANNEL_IDS/)
    end

    it 'retries once on concurrent Contact RecordNotUnique in bulk mode and merges cleanly' do
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-uniq', contact: { phoneNumber: '+5573999009988', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-uniq', phone: '+5573999009988', channel: ch_psr2, created_at: '2026-08-01T10:00:00Z',
        messages: [{ id: 'u-uniq', eventAtUTC: '2026-08-01T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Após race' }]
      )
      called_once = false
      allow(Contact).to receive(:insert_all!).and_wrap_original do |orig, *args, **kwargs|
        if called_once
          orig.call(*args, **kwargs)
        else
          called_once = true
          create(:contact, account: account, phone_number: '+5573999009988', identifier: '5573999009988')
          raise ActiveRecord::RecordNotUnique, 'uniq_identifier_per_account_contact'
        end
      end

      result = build_importer(dry_run: false).perform

      expect(result.stats).to include('chats_created' => 1, 'chats_failed' => 0, 'messages_imported' => 1)
      expect(account.contacts.count).to eq(1)
    end

    it 'merges multiple Umbler chats of the same customer across channels and Brazilian phone variants chronologically' do
      stub_channels([ch_psr2, ch_psr3])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-c1', contact: { phoneNumber: '+5573999887766', contactType: 'DirectMessage' } }])
      stub_chats_page(channel_id: 'ch-psr-03', items: [{ id: 'chat-c2', contact: { phoneNumber: '+557399887766', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-c1', phone: '+5573999887766', channel: ch_psr2, created_at: '2026-08-10T10:00:00Z',
        messages: [{ id: 'mc1', eventAtUTC: '2026-08-10T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Canal 02' }]
      )
      stub_chat_detail(
        chat_id: 'chat-c2', phone: '+557399887766', channel: ch_psr3, created_at: '2026-07-01T10:00:00Z',
        messages: [
          { id: 'mc2-old', eventAtUTC: '2026-07-01T10:05:00Z', source: 'Contact', messageType: 'Text', content: 'Canal 03 antigo' },
          { id: 'mc2-new', eventAtUTC: '2026-09-15T10:05:00Z', source: 'Member', messageType: 'Text', content: 'Canal 03 recente' }
        ]
      )

      result = build_importer(dry_run: false).perform
      conv = account.conversations.sole

      expect(result.stats).to include('chats_created' => 1, 'chats_merged' => 1, 'contacts_created' => 1, 'contacts_reused' => 1)
      expect(account.contacts.count).to eq(1)
      expect(inbox.contact_inboxes.count).to eq(1)
      expect(conv.additional_attributes['umbler_imported_chat_ids']).to contain_exactly('chat-c1', 'chat-c2')
      expect(conv).to have_attributes(
        status: 'open', created_at: Time.iso8601('2026-07-01T10:00:00Z'), last_activity_at: Time.iso8601('2026-09-15T10:05:00Z')
      )
      expect(conv.messages.reorder(:created_at, :id).pluck(:content)).to eq(['Canal 03 antigo', 'Canal 02', 'Canal 03 recente'])
    end

    it 're-checks Ryze cutoff inside the write transaction and purges orphan blobs if a live message arrives mid-download' do
      png = Rails.root.join('spec/assets/avatar.png').binread
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', items: [{ id: 'chat-race', contact: { phoneNumber: '+5573999556677', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-race', phone: '+5573999556677', channel: ch_psr2, created_at: '2026-11-26T10:00:00Z',
        messages: [{
          id: 'race-img', eventAtUTC: '2026-11-26T10:05:00Z', source: 'Contact', messageType: 'Image',
          file: { url: "https://#{media_host}/race.png", contentType: 'image/png', originalName: 'race.png' }
        }]
      )
      stub_request(:get, "https://#{media_host}/race.png").to_return(status: 200, body: png, headers: { 'Content-Type' => 'image/png' })

      allow(UmblerImport::RecordWriter).to receive(:new).and_wrap_original do |original, **kwargs|
        create_live_ryze_conversation(phone: '+5573999556677')
        original.call(**kwargs)
      end

      result = build_importer(ryze_overlap_channel_ids: ['ch-psr-02'], dry_run: false).perform

      expect(result.stats).to include(
        'chats_skipped_ryze_overlap' => 1, 'messages_imported' => 0,
        'messages_skipped_ryze_overlap' => 1, 'media_downloaded' => 0, 'media_bytes' => 0
      )
      expect(ActiveStorage::Blob.count).to eq(0)
      expect(account.messages.where(source_id: 'umbler:race-img')).to be_empty
    end
  end

  describe 'idempotency, checkpoint resume, disk guard, and error isolation' do
    it 'is idempotent on re-run and resumes cleanly from STATE_FILE after LIMIT' do
      stub_channels([ch_psr2])
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 0, total: 2,
        items: [
          { id: 'chat-1', contact: { phoneNumber: '+5573999440001', contactType: 'DirectMessage' } },
          { id: 'chat-2', contact: { phoneNumber: '+5573999440002', contactType: 'DirectMessage' } }
        ]
      )
      page2 = stub_chats_page(
        channel_id: 'ch-psr-02', skip: 1, total: 2,
        items: [{ id: 'chat-2', contact: { phoneNumber: '+5573999440002', contactType: 'DirectMessage' } }]
      )
      stub_chat_detail(
        chat_id: 'chat-1', phone: '+5573999440001', channel: ch_psr2,
        messages: [{ id: 'm1', eventAtUTC: '2026-08-01T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Um' }]
      )
      stub_chat_detail(
        chat_id: 'chat-2', phone: '+5573999440002', channel: ch_psr2,
        messages: [{ id: 'm2', eventAtUTC: '2026-08-02T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Dois' }]
      )

      first = build_importer(limit: 1, dry_run: false).perform
      resumed = build_importer(limit: 5, dry_run: false).perform
      rerun = build_importer(batch_id: 'bulk-spec-2', state_file: File.join(state_dir, 'bulk-2.json'), dry_run: false).perform

      expect(first.status).to eq('limit_reached')
      expect(resumed.status).to eq('completed')
      expect(page2).to have_been_requested.once
      expect(account.conversations.count).to eq(2)
      expect(rerun.stats).to include('chats_skipped_already_imported' => 2, 'messages_imported' => 0, 'messages_deduped' => 2)
      expect(account.messages.count).to eq(2)
    end

    it 'pauses cleanly when free disk drops below MIN_FREE_DISK_GB and finishes after disk recovers' do
      stub_channels([ch_psr2])
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 0, total: 2,
        items: [
          { id: 'chat-d1', contact: { phoneNumber: '+5573999660001', contactType: 'DirectMessage' } },
          { id: 'chat-d2', contact: { phoneNumber: '+5573999660002', contactType: 'DirectMessage' } }
        ]
      )
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 1, total: 2,
        items: [{ id: 'chat-d2', contact: { phoneNumber: '+5573999660002', contactType: 'DirectMessage' } }]
      )
      stub_chat_detail(
        chat_id: 'chat-d1', phone: '+5573999660001', channel: ch_psr2,
        messages: [{ id: 'md1', eventAtUTC: '2026-08-01T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Antes disco' }]
      )
      stub_chat_detail(
        chat_id: 'chat-d2', phone: '+5573999660002', channel: ch_psr2,
        messages: [{ id: 'md2', eventAtUTC: '2026-08-02T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Depois disco' }]
      )

      readings = [50.gigabytes, 18.gigabytes]
      dropping_guard = UmblerImport::DiskGuard.new(min_free_gb: 20.0, path: state_dir, free_bytes_reader: ->(_p) { readings.shift || 18.gigabytes })

      paused = build_importer(disk_guard: dropping_guard, dry_run: false).perform
      saved = JSON.parse(File.read(state_file))
      resumed = build_importer(disk_guard: healthy_disk, dry_run: false).perform

      expect(paused.status).to eq('paused_low_disk')
      expect(saved['channels']['ch-psr-02']['next_skip']).to eq(1)
      expect(resumed.status).to eq('completed')
      expect(account.conversations.count).to eq(2)
      expect(account.messages.pluck(:source_id)).to contain_exactly('umbler:md1', 'umbler:md2')
    end

    it 'isolates single-chat failures, continues importing, and aborts after max_consecutive_errors rewinding cursor' do
      stub_channels([ch_psr2])
      stub_chats_page(
        channel_id: 'ch-psr-02', skip: 0, total: 4,
        items: [
          { id: 'chat-err-1', contact: { phoneNumber: '+5573999770001', contactType: 'DirectMessage' } },
          { id: 'chat-ok-1', contact: { phoneNumber: '+5573999770002', contactType: 'DirectMessage' } },
          { id: 'chat-err-2', contact: { phoneNumber: '+5573999770003', contactType: 'DirectMessage' } },
          { id: 'chat-err-3', contact: { phoneNumber: '+5573999770004', contactType: 'DirectMessage' } }
        ]
      )
      %w[chat-err-1 chat-err-2 chat-err-3].each do |bad_id|
        stub_request(:get, "https://app-utalk.umbler.com/api/v1/chats/#{bad_id}/")
          .with(query: { organizationId: org_id, includeMessages: '0', includeMetadata: 'false' })
          .to_return(status: 404, body: 'not found')
      end
      stub_chat_detail(
        chat_id: 'chat-ok-1', phone: '+5573999770002', channel: ch_psr2,
        messages: [{ id: 'mok1', eventAtUTC: '2026-08-01T10:01:00Z', source: 'Contact', messageType: 'Text', content: 'Sobreviveu' }]
      )

      result = build_importer(max_consecutive_errors: 2, progress_every: 1, dry_run: false).perform
      saved = JSON.parse(File.read(state_file))

      expect(result.status).to eq('aborted_consecutive_errors')
      expect(result.stats).to include('chats_created' => 1, 'chats_failed' => 3)
      expect(result.failures.map { |f| f['umbler_chat_id'] }).to eq(%w[chat-err-1 chat-err-2 chat-err-3])
      expect(saved['channels']['ch-psr-02']['next_skip']).to eq(2)
      expect(output_io.string).to include('[Umbler bulk] channel=Atendimento PSR 02')
      expect(output_io.string).not_to include(token, '+5573999770002')
    end

    it 'inherits original batch_id and window when resuming with STATE_FILE alone and purges partial blobs on mid-chat low disk' do
      png = Rails.root.join('spec/assets/avatar.png').binread
      stub_channels([ch_psr2])
      stub_chats_page(channel_id: 'ch-psr-02', skip: 0, total: 1,
                      items: [{ id: 'chat-mid', contact: { phoneNumber: '+5573999880011', contactType: 'DirectMessage' } }])
      stub_chat_detail(
        chat_id: 'chat-mid', phone: '+5573999880011', channel: ch_psr2,
        messages: [
          { id: 'img-2', eventAtUTC: '2026-08-01T10:02:00Z', source: 'Contact', messageType: 'Image',
            file: { url: "https://#{media_host}/mid2.png", contentType: 'image/png', originalName: 'mid2.png' } },
          { id: 'img-1', eventAtUTC: '2026-08-01T10:01:00Z', source: 'Contact', messageType: 'Image',
            file: { url: "https://#{media_host}/mid1.png", contentType: 'image/png', originalName: 'mid1.png' } }
        ]
      )
      stub_request(:get, "https://#{media_host}/mid1.png").to_return(status: 200, body: png, headers: { 'Content-Type' => 'image/png' })
      stub_request(:get, "https://#{media_host}/mid2.png").to_return(status: 200, body: png, headers: { 'Content-Type' => 'image/png' })

      readings = [50.gigabytes, 50.gigabytes, 15.gigabytes]
      mid_drop = UmblerImport::DiskGuard.new(min_free_gb: 20.0, path: state_dir, free_bytes_reader: ->(_p) { readings.shift || 15.gigabytes })

      paused = build_importer(batch_id: 'orig-batch-42', disk_guard: mid_drop, dry_run: false).perform
      expect(paused.status).to eq('paused_low_disk')
      expect(ActiveStorage::Blob.count).to eq(0)

      resumed = described_class.new(
        account: account, inbox: inbox, token: token, organization_id: org_id,
        state_file: state_file, disk_guard: healthy_disk, request_interval_ms: 0,
        sleeper: ->(_) {}, output: output_io, dry_run: false
      ).perform

      expect(resumed.status).to eq('completed')
      expect(resumed.batch_id).to eq('orig-batch-42')
      expect(account.messages.pluck(:additional_attributes).map { |a| a['umbler_import_batch_id'] }.uniq).to eq(['orig-batch-42'])
      expect(ActiveStorage::Blob.count).to eq(2)
    end
  end
end
