require 'rails_helper'

RSpec.describe UmblerImport::PilotRollback do
  include ActiveJob::TestHelper

  let!(:account) { create(:account) }
  let!(:channel_api) { create(:channel_api, account: account, webhook_url: 'https://bridge.example.test/wh') }
  let!(:inbox) { channel_api.reload.inbox }
  let(:batch_id) { 'umbler-pilot-rollback-1' }

  def seed_imported_batch(target_account: account, target_inbox: inbox, batch: batch_id, phone: '+5573999887766', suffix: '1')
    digits = phone.delete_prefix('+')
    attrs = { 'umbler_historical_import' => true, 'umbler_import_batch_id' => batch }
    contact = create(:contact, account: target_account, phone_number: phone, identifier: digits, additional_attributes: attrs)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: target_inbox, source_id: digits)
    conversation = create(:conversation, account: target_account, inbox: target_inbox, contact: contact,
                                         contact_inbox: contact_inbox, status: :open, additional_attributes: attrs)
    message = create(
      :message, account: target_account, inbox: target_inbox, conversation: conversation, sender: contact,
                message_type: :incoming, source_id: "umbler:msg-#{suffix}",
                additional_attributes: { 'ryze_historical_sync' => true, 'umbler_import_batch_id' => batch }
    )
    blob = attach_sample_blob(target_account, message, suffix)
    { contact: contact, contact_inbox: contact_inbox, conversation: conversation, message: message, blob: blob }
  end

  def attach_sample_blob(target_account, message, suffix)
    now = Time.iso8601('2026-02-01T12:00:00Z')
    blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new('binary-media-payload'), filename: "file-#{suffix}.png", content_type: 'image/png', identify: false
    )
    att_id = Attachment.insert_all!( # rubocop:disable Rails/SkipsModelValidations
      [{ account_id: target_account.id, message_id: message.id, file_type: 0, created_at: now, updated_at: now }],
      returning: %w[id]
    ).rows.first.first
    ActiveStorage::Attachment.insert_all!( # rubocop:disable Rails/SkipsModelValidations
      [{ name: 'file', record_type: 'Attachment', record_id: att_id, blob_id: blob.id, created_at: now }]
    )
    blob
  end

  before { clear_enqueued_jobs }

  it 'reports counts accurately in dry_run without deleting any records or blobs' do
    seeded = seed_imported_batch
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: true).perform

    expect(result).to have_attributes(
      dry_run: true, messages_deleted: 1, attachments_deleted: 1, blobs_purged: 1,
      conversations_deleted: 1, contact_inboxes_deleted: 1, contacts_deleted: 1
    )
    expect(Contact.exists?(seeded[:contact].id)).to be(true)
    expect(ActiveStorage::Blob.exists?(seeded[:blob].id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'deletes only records and taggings from the target account and batch and purges orphan blobs with zero jobs' do
    target = seed_imported_batch(batch: batch_id, phone: '+5573999887766', suffix: 'target')
    tag = ActsAsTaggableOn::Tag.find_or_create_with_like_by_name('cliente-vip')
    target[:contact].taggings.create!(tag: tag, context: 'labels')
    target[:conversation].taggings.create!(tag: tag, context: 'labels')

    other = seed_imported_batch(batch: 'other-batch', phone: '+5573999887755', suffix: 'other')
    other_account = create(:account)
    other_inbox = create(:channel_api, account: other_account).reload.inbox
    foreign_acc = seed_imported_batch(
      target_account: other_account, target_inbox: other_inbox, batch: batch_id, phone: '+5573999887744', suffix: 'foreign'
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(
      dry_run: false, messages_deleted: 1, attachments_deleted: 1, blobs_purged: 1,
      conversations_deleted: 1, contact_inboxes_deleted: 1, contacts_deleted: 1
    )
    expect(Conversation.exists?(target[:conversation].id)).to be(false)
    expect(Contact.exists?(target[:contact].id)).to be(false)
    expect(ActsAsTaggableOn::Tagging.where(taggable_id: [target[:contact].id, target[:conversation].id])).to be_empty
    expect(Contact.exists?(other[:contact].id)).to be(true)
    expect(Contact.exists?(foreign_acc[:contact].id)).to be(true)
    expect(enqueued_jobs).to be_empty
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'never deletes a contact or contact_inbox that has another conversation outside the batch' do
    seeded = seed_imported_batch
    live_conversation = create(
      :conversation, account: account, inbox: inbox, contact: seeded[:contact], contact_inbox: seeded[:contact_inbox], status: :open
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(
      conversations_deleted: 1, contacts_deleted: 0,
      contacts_preserved_with_other_conversations: 1, contact_inboxes_deleted: 0
    )
    expect(Conversation.exists?(seeded[:conversation].id)).to be(false)
    expect(Conversation.exists?(live_conversation.id)).to be(true)
    expect(Contact.exists?(seeded[:contact].id)).to be(true)
    expect(ContactInbox.exists?(seeded[:contact_inbox].id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'never deletes a pre-existing contact or its contact_inbox when the batch reused an existing contact' do
    existing_contact = create(:contact, account: account, phone_number: '+5573999776655')
    existing_ci = create(:contact_inbox, contact: existing_contact, inbox: inbox, source_id: '5573999776655@s.whatsapp.net')
    conversation = create(
      :conversation, account: account, inbox: inbox, contact: existing_contact, contact_inbox: existing_ci, status: :resolved,
                     additional_attributes: { 'umbler_historical_import' => true, 'umbler_import_batch_id' => batch_id }
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(conversations_deleted: 1, contact_inboxes_deleted: 0, contacts_deleted: 0)
    expect(Conversation.exists?(conversation.id)).to be(false)
    expect(Contact.exists?(existing_contact.id)).to be(true)
    expect(ContactInbox.exists?(existing_ci.id)).to be(true)
  end

  it 'preserves a conversation and contact if new non-batch messages or manual notes were added after import' do
    seeded = seed_imported_batch
    live_message = create(
      :message, account: account, inbox: inbox, conversation: seeded[:conversation],
                sender: seeded[:contact], message_type: :incoming, content: 'Nova mensagem ao vivo'
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(
      messages_deleted: 1, conversations_deleted: 0,
      conversations_preserved_with_other_messages: 1,
      contacts_deleted: 0, contacts_preserved_with_other_conversations: 1
    )
    expect(Message.exists?(seeded[:message].id)).to be(false)
    expect(Message.exists?(live_message.id)).to be(true)
    expect(Conversation.exists?(seeded[:conversation].id)).to be(true)
    expect(Contact.exists?(seeded[:contact].id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'preserves a conversation with zero batch messages if a live message arrived later' do
    attrs = { 'umbler_historical_import' => true, 'umbler_import_batch_id' => batch_id }
    contact = create(:contact, account: account, phone_number: '+5573999001122', additional_attributes: attrs)
    contact_inbox = create(:contact_inbox, contact: contact, inbox: inbox, source_id: '5573999001122@s.whatsapp.net')
    conversation = create(:conversation, account: account, inbox: inbox, contact: contact,
                                         contact_inbox: contact_inbox, status: :resolved, additional_attributes: attrs)
    create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact, message_type: :incoming, content: 'Oi ao vivo')
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(conversations_deleted: 0, conversations_preserved_with_other_messages: 1, contacts_deleted: 0)
    expect(Conversation.exists?(conversation.id)).to be(true)
    expect(Contact.exists?(contact.id)).to be(true)
  end

  it 'preserves a batch contact if a manual Note was added to it' do
    seeded = seed_imported_batch
    user = create(:user, account: account)
    create(:note, account: account, contact: seeded[:contact], user: user, content: 'Cliente pediu retorno')
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(conversations_deleted: 1, contacts_deleted: 0, contacts_preserved_with_other_conversations: 1)
    expect(Contact.exists?(seeded[:contact].id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'preserves an open batch conversation and contact if a Psr::SalesTask was created on it' do
    seeded = seed_imported_batch
    user = create(:user, account: account)
    task = Psr::SalesTask.create!(
      account: account, user: user, conversation: seeded[:conversation],
      title: 'Retornar orçamento', due_at: 1.day.from_now
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result).to have_attributes(
      conversations_deleted: 0, conversations_preserved_with_other_messages: 1,
      contacts_deleted: 0, contacts_preserved_with_other_conversations: 1
    )
    expect(Conversation.exists?(seeded[:conversation].id)).to be(true)
    expect(Contact.exists?(seeded[:contact].id)).to be(true)
    expect(Psr::SalesTask.exists?(task.id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end

  it 'does not purge a blob still referenced by another attachment outside the batch' do
    seeded = seed_imported_batch
    other_msg = create(:message, account: account, inbox: inbox, conversation: create(:conversation, account: account, inbox: inbox))
    now = Time.current
    other_att_id = Attachment.insert_all!( # rubocop:disable Rails/SkipsModelValidations
      [{ account_id: account.id, message_id: other_msg.id, file_type: 0, created_at: now, updated_at: now }],
      returning: %w[id]
    ).rows.first.first
    ActiveStorage::Attachment.insert_all!( # rubocop:disable Rails/SkipsModelValidations
      [{ name: 'file', record_type: 'Attachment', record_id: other_att_id, blob_id: seeded[:blob].id, created_at: now }]
    )
    clear_enqueued_jobs

    result = described_class.new(account: account, batch_id: batch_id, dry_run: false).perform

    expect(result.blobs_purged).to eq(0)
    expect(ActiveStorage::Blob.exists?(seeded[:blob].id)).to be(true)
  ensure
    ActiveStorage::Blob.find_each(&:purge)
  end
end
