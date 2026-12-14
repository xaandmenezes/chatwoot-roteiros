require 'securerandom'

class UmblerImport::RecordWriter
  class LockAcquisitionError < StandardError; end

  ALLOWED_CONVERSATION_STATUSES = %w[open resolved].freeze
  DEFAULT_CONVERSATION_STATUS = 'open'.freeze
  MESSAGE_INSERT_BATCH_SIZE = UmblerImport::MessagePersister::BATCH_SIZE
  PHONE_LOCK_TTL_SECONDS = 30

  WriteOutcome = Struct.new(:contact, :contact_inbox, :conversation, :imported_count, :deduped_count, keyword_init: true)

  def self.normalize_conversation_status!(value)
    return DEFAULT_CONVERSATION_STATUS if value.nil?

    normalized = value.to_s.strip.downcase if value.is_a?(String) || value.is_a?(Symbol)
    return normalized if ALLOWED_CONVERSATION_STATUSES.include?(normalized)

    raise ArgumentError, "Invalid conversation_status #{value.inspect}; allowed values: #{ALLOWED_CONVERSATION_STATUSES.join(', ')}"
  end

  def initialize(account:, inbox:, batch_id:, require_new_contact:, conversation_status: DEFAULT_CONVERSATION_STATUS)
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @require_new_contact = require_new_contact
    @conversation_status = self.class.normalize_conversation_status!(conversation_status)
  end

  def write!(selection:, mapped_messages:, label_applier:, label_resolution:, timestamps:)
    with_contact_phone_lock(selection.phone_number) do
      ActiveRecord::Base.transaction do
        enforce_new_contact_under_transaction!(selection.phone_number)
        contact = find_or_insert_contact!(selection, timestamps)
        contact_inbox = find_or_insert_contact_inbox!(contact, selection.phone_number, timestamps[:chat_created_at])
        conversation = find_or_insert_conversation!(selection, contact, contact_inbox, timestamps)
        imported_count, deduped_count = persist_messages!(conversation, contact, mapped_messages)
        label_applier.apply!(contact: contact, conversation: conversation, resolution: label_resolution)

        WriteOutcome.new(
          contact: contact, contact_inbox: contact_inbox, conversation: conversation,
          imported_count: imported_count, deduped_count: deduped_count
        )
      end
    end
  end

  private

  def with_contact_phone_lock(phone_number)
    canonical = UmblerImport::PhoneMatcher.canonical_key(phone_number)
    lock_key = "UMBLER_IMPORT_CONTACT_LOCK:#{@account.id}:#{canonical}"
    lock_token = SecureRandom.uuid
    acquired = Redis::Alfred.set(lock_key, lock_token, nx: true, ex: PHONE_LOCK_TTL_SECONDS)
    raise LockAcquisitionError, "Concurrent import in progress for #{UmblerImport::PhoneMatcher.mask(phone_number)}" unless acquired

    yield
  ensure
    Redis::Alfred.delete_if_equals(lock_key, lock_token) if acquired
  end

  def enforce_new_contact_under_transaction!(phone)
    return unless @require_new_contact
    return unless UmblerImport::PhoneMatcher.contact_exists?(@account, phone, inbox: @inbox)

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(phone)} already exists in account #{@account.id}; refusing to import"
  end

  def find_or_insert_contact!(selection, timestamps)
    existing = UmblerImport::PhoneMatcher.existing_contacts(@account, selection.phone_number, inbox: @inbox).first
    return existing if existing

    attrs = build_contact_attributes(selection, timestamps)
    # Use insert_all! to avoid Contact callbacks (CONTACT_CREATED, webhooks, ContactIpLookupJob).
    id = Contact.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    Contact.find(id)
  rescue ActiveRecord::RecordNotUnique
    raise unless @require_new_contact

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(selection.phone_number)} already exists in account #{@account.id}; refusing to import"
  end

  def build_contact_attributes(selection, timestamps)
    raw_contact = selection.chat['contact'].is_a?(Hash) ? selection.chat['contact'] : {}
    name = raw_contact['name'].to_s.strip.presence || selection.phone_number
    {
      account_id: @account.id, name: name.truncate(ApplicationRecord::MAX_STRING_COLUMN_LENGTH, omission: ''),
      phone_number: selection.phone_number, identifier: UmblerImport::PhoneMatcher.primary_source_id(selection.phone_number),
      contact_type: Contact.contact_types[:lead], last_activity_at: timestamps[:last_activity_at], custom_attributes: {},
      created_at: timestamps[:contact_created_at], updated_at: timestamps[:last_activity_at],
      additional_attributes: {
        'umbler_historical_import' => true, 'umbler_import_batch_id' => @batch_id,
        'umbler_contact_id' => raw_contact['id'].to_s.presence
      }.compact
    }
  end

  def find_or_insert_contact_inbox!(contact, phone_number, created_at)
    source_id = UmblerImport::PhoneMatcher.primary_source_id(phone_number)
    existing = @inbox.contact_inboxes.find_by(contact_id: contact.id, source_id: source_id) ||
               @inbox.contact_inboxes.find_by(contact_id: contact.id)
    return existing if existing

    insert_contact_inbox!(contact, source_id, phone_number, created_at)
  end

  def insert_contact_inbox!(contact, source_id, phone_number, created_at)
    attrs = {
      contact_id: contact.id, inbox_id: @inbox.id, source_id: source_id,
      hmac_verified: false, pubsub_token: ContactInbox.generate_unique_secure_token,
      created_at: created_at, updated_at: created_at
    }
    id = ContactInbox.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    ContactInbox.find(id)
  rescue ActiveRecord::RecordNotUnique
    raise unless @require_new_contact

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(phone_number)} already exists in inbox #{@inbox.id}; refusing to import"
  end

  def find_or_insert_conversation!(selection, contact, contact_inbox, timestamps)
    identifier = "umbler:#{selection.chat.fetch('id')}"
    existing = @account.conversations.find_by(inbox_id: @inbox.id, identifier: identifier)
    return existing if existing

    attrs = build_conversation_attributes(selection, contact, contact_inbox, identifier, timestamps)
    # Use insert_all! so CONVERSATION_CREATED, auto-assignment, SLA, webhooks, and activity messages never fire.
    id = Conversation.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    Conversation.find(id)
  end

  def build_conversation_attributes(selection, contact, contact_inbox, identifier, timestamps)
    {
      account_id: @account.id, inbox_id: @inbox.id, contact_id: contact.id, contact_inbox_id: contact_inbox.id,
      status: Conversation.statuses.fetch(@conversation_status), assignee_id: nil, waiting_since: nil, identifier: identifier,
      first_reply_created_at: timestamps[:first_reply_at], status_changed_at: timestamps[:last_activity_at],
      last_activity_at: timestamps[:last_activity_at], created_at: timestamps[:chat_created_at],
      updated_at: timestamps[:last_activity_at], additional_attributes: conversation_additional_attributes(selection),
      custom_attributes: {}
    }
  end

  def conversation_additional_attributes(selection)
    channel = selection.channel.is_a?(Hash) ? selection.channel : {}
    # Intentionally omit whatsapp_jid and ryze_* keys so Ryze::OutgoingEditEligibility.matching_direct_conversation
    # never raises ActiveRecord::SoleRecordExceeded when a future live conversation is created for this contact.
    {
      'umbler_historical_import' => true,
      'umbler_import_batch_id' => @batch_id,
      'umbler_chat_id' => selection.chat.fetch('id'),
      'umbler_channel_id' => channel['id'].to_s.presence,
      'umbler_channel_name' => channel['name'].to_s.presence,
      'umbler_contact_id' => selection.chat.dig('contact', 'id').to_s.presence
    }.compact
  end

  def persist_messages!(conversation, contact, mapped_messages)
    UmblerImport::MessagePersister.new.persist!(
      conversation: conversation,
      contact: contact,
      mapped_messages: mapped_messages
    )
  end
end
