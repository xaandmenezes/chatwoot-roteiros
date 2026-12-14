require 'securerandom'

class UmblerImport::RecordWriter
  class LockAcquisitionError < StandardError; end

  ALLOWED_CONVERSATION_STATUSES = %w[open resolved].freeze
  DEFAULT_CONVERSATION_STATUS = 'open'.freeze
  MESSAGE_INSERT_BATCH_SIZE = UmblerImport::MessagePersister::BATCH_SIZE
  PHONE_LOCK_TTL_SECONDS = 30

  WriteOutcome = Struct.new(
    :contact, :contact_inbox, :conversation, :imported_count, :deduped_count,
    :contact_created, :conversation_created, :skipped_ryze_overlap_count,
    keyword_init: true
  )

  def self.normalize_conversation_status!(value)
    return DEFAULT_CONVERSATION_STATUS if value.nil?

    normalized = value.to_s.strip.downcase if value.is_a?(String) || value.is_a?(Symbol)
    return normalized if ALLOWED_CONVERSATION_STATUSES.include?(normalized)

    raise ArgumentError, "Invalid conversation_status #{value.inspect}; allowed values: #{ALLOWED_CONVERSATION_STATUSES.join(', ')}"
  end

  def initialize(account:, inbox:, batch_id:, require_new_contact:, **options)
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @require_new_contact = require_new_contact
    @conversation_status = self.class.normalize_conversation_status!(options[:conversation_status])
    @merge_existing = options.fetch(:merge_into_existing_conversation, false)
    @ryze_overlap_channel = options.fetch(:ryze_overlap_channel, false)
    @ryze_cutoff_at = options[:ryze_cutoff_at]
    @contact_writer = UmblerImport::ContactWriter.new(
      account: @account, inbox: @inbox, batch_id: @batch_id, require_new_contact: @require_new_contact
    )
    @conversation_merger = UmblerImport::ConversationMerger.new(
      account: @account, inbox: @inbox, batch_id: @batch_id, conversation_status: @conversation_status
    )
  end

  def write!(selection:, mapped_messages:, label_applier:, label_resolution:, timestamps:)
    payload = {
      selection: selection, mapped_messages: mapped_messages,
      label_applier: label_applier, label_resolution: label_resolution, timestamps: timestamps
    }
    with_contact_phone_lock(selection.phone_number) do
      execute_with_unique_retry(payload)
    end
  end

  private

  def execute_with_unique_retry(payload)
    retried = false
    begin
      ActiveRecord::Base.transaction { persist_under_transaction!(payload) }
    rescue ActiveRecord::RecordNotUnique
      raise unless @merge_existing && !@require_new_contact && !retried

      retried = true
      retry
    end
  end

  def persist_under_transaction!(payload)
    selection = payload[:selection]
    enforce_new_contact_under_transaction!(selection.phone_number)
    existing_contact = UmblerImport::PhoneMatcher.resolve_existing_contact(@account, selection.phone_number, inbox: @inbox)
    existing_conversation = @conversation_merger.find_existing(
      contact: existing_contact, umbler_chat_id: selection.chat.fetch('id'), merge_existing: @merge_existing
    )
    filtered_messages, overlap_skipped = apply_transactional_ryze_cutoff(
      payload[:mapped_messages], existing_contact: existing_contact, existing_conversation: existing_conversation
    )
    return skipped_overlap_outcome(existing_contact, existing_conversation, overlap_skipped) if filtered_messages.empty? && overlap_skipped.positive?

    effective_timestamps = UmblerImport::RyzeOverlapGuard.adjust_timestamps_for_filtered(payload[:timestamps], filtered_messages, overlap_skipped)
    write_records!(
      payload.merge(
        existing_contact: existing_contact, existing_conversation: existing_conversation,
        filtered_messages: filtered_messages, timestamps: effective_timestamps, overlap_skipped: overlap_skipped
      )
    )
  end

  def write_records!(ctx)
    contact, contact_created = @contact_writer.find_or_insert_contact!(ctx[:existing_contact], ctx[:selection], ctx[:timestamps])
    contact_inbox = @contact_writer.find_or_insert_contact_inbox!(contact, ctx[:selection].phone_number, ctx[:timestamps][:chat_created_at])
    conversation, conversation_created = resolve_or_insert_conversation!(ctx, contact, contact_inbox)
    was_live = !conversation_created && UmblerImport::RyzeOverlapGuard.live_conversation?(conversation)
    imported_count, deduped_count = persist_messages!(conversation, contact, ctx[:filtered_messages])
    unless conversation_created
      @conversation_merger.update_after_merge!(
        conversation: conversation, selection: ctx[:selection], timestamps: ctx[:timestamps],
        imported_count: imported_count, was_live: was_live
      )
    end
    apply_labels_safely!(ctx, contact: contact, conversation: conversation, flags: { contact_created: contact_created, was_live: was_live })

    WriteOutcome.new(
      contact: contact, contact_inbox: contact_inbox, conversation: conversation,
      imported_count: imported_count, deduped_count: deduped_count,
      contact_created: contact_created, conversation_created: conversation_created,
      skipped_ryze_overlap_count: ctx[:overlap_skipped]
    )
  end

  def resolve_or_insert_conversation!(ctx, contact, contact_inbox)
    return [ctx[:existing_conversation], false] if ctx[:existing_conversation]

    created = @conversation_merger.insert_new!(
      selection: ctx[:selection], contact: contact, contact_inbox: contact_inbox, timestamps: ctx[:timestamps]
    )
    [created, true]
  end

  def apply_labels_safely!(ctx, contact:, conversation:, flags:)
    target_contact = flags[:contact_created] || contact.additional_attributes&.fetch('umbler_historical_import', nil) == true ? contact : nil
    target_conversation = flags[:was_live] ? nil : conversation
    ctx[:label_applier].apply!(contact: target_contact, conversation: target_conversation, resolution: ctx[:label_resolution])
  end

  def apply_transactional_ryze_cutoff(mapped_messages, existing_contact:, existing_conversation:)
    cutoff = UmblerImport::RyzeOverlapGuard.cutoff_for(
      overlap_channel: @ryze_overlap_channel, conversation: existing_conversation,
      contact: existing_contact, inbox: @inbox, options: { explicit_cutoff_at: @ryze_cutoff_at }
    )
    UmblerImport::RyzeOverlapGuard.filter_mapped_messages(mapped_messages, cutoff: cutoff)
  end

  def skipped_overlap_outcome(contact, conversation, overlap_skipped)
    WriteOutcome.new(
      contact: contact, contact_inbox: nil, conversation: conversation,
      imported_count: 0, deduped_count: 0, contact_created: false,
      conversation_created: false, skipped_ryze_overlap_count: overlap_skipped
    )
  end

  def with_contact_phone_lock(phone_number)
    lock_key = "UMBLER_IMPORT_CONTACT_LOCK:#{@account.id}:#{UmblerImport::PhoneMatcher.canonical_key(phone_number)}"
    lock_token = SecureRandom.uuid
    acquired = Redis::Alfred.set(lock_key, lock_token, nx: true, ex: PHONE_LOCK_TTL_SECONDS)
    raise LockAcquisitionError, "Concurrent import in progress for #{UmblerImport::PhoneMatcher.mask(phone_number)}" unless acquired

    yield
  ensure
    Redis::Alfred.delete_if_equals(lock_key, lock_token) if acquired
  end

  def enforce_new_contact_under_transaction!(phone)
    return unless @require_new_contact && UmblerImport::PhoneMatcher.contact_exists?(@account, phone, inbox: @inbox)

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(phone)} already exists in account #{@account.id}; refusing to import"
  end

  def persist_messages!(conversation, contact, mapped_messages)
    UmblerImport::MessagePersister.new.persist!(conversation: conversation, contact: contact, mapped_messages: mapped_messages)
  end
end
