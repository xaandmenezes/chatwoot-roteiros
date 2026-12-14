class UmblerImport::BulkChatProcessor
  Outcome = Struct.new(
    :status, :contact_created, :messages_total, :messages_imported, :messages_deduped,
    :messages_skipped_ryze_overlap, :media_total, :media_downloaded, :media_fallback, :media_bytes,
    keyword_init: true
  )

  def initialize(account:, inbox:, client:, config:, disk_guard:)
    @account = account
    @inbox = inbox
    @client = client
    @config = config
    @conversation_merger = UmblerImport::ConversationMerger.new(
      account: @account, inbox: @inbox, batch_id: config[:batch_id], conversation_status: config[:conversation_status]
    )
    @preparer = UmblerImport::MessagePreparer.new(
      account: @account, inbox: @inbox, batch_id: config[:batch_id], token: config[:token],
      options: {
        max_media_bytes: config[:max_media_bytes], dry_run: config[:dry_run],
        skip_media: config[:skip_media], disk_guard: disk_guard
      }
    )
  end

  def process(summary:, channel:)
    early = early_skip_outcome(summary)
    return early if early

    full_chat = @client.fetch_chat(summary['id'].to_s.strip)
    validated = validate_full_chat(full_chat)
    return validated if validated.is_a?(Outcome)

    process_validated_chat(full_chat: full_chat, phone: validated, channel: channel)
  end

  private

  def early_skip_outcome(summary)
    return skip_outcome(:skipped_invalid_phone) if summary['id'].blank?
    return skip_outcome(:skipped_group) if group_contact?(summary['contact'])
    return skip_outcome(:skipped_out_of_window) if after_explicit_until?(summary)

    nil
  end

  def validate_full_chat(full_chat)
    return skip_outcome(:skipped_group) if group_contact?(full_chat['contact'])
    return skip_outcome(:skipped_out_of_window) if after_explicit_until?(full_chat)

    phone = UmblerImport::PhoneMatcher.normalize(full_chat.dig('contact', 'phoneNumber'))
    return skip_outcome(:skipped_invalid_phone) unless phone

    phone
  end

  def process_validated_chat(full_chat:, phone:, channel:)
    chat_id = full_chat.fetch('id')
    overlap_channel = @config[:ryze_overlap_channel_ids].include?(channel['id'].to_s)
    existing_contact, existing_conversation = lookup_existing_records(phone, chat_id)
    cutoff = UmblerImport::RyzeOverlapGuard.cutoff_for(
      overlap_channel: overlap_channel, conversation: existing_conversation,
      contact: existing_contact, inbox: @inbox, options: { explicit_cutoff_at: @config[:ryze_cutoff_at] }
    )
    raw_messages = @client.fetch_all_messages(chat_id: chat_id)
    return skip_outcome(:skipped_empty) if raw_messages.empty?

    filtered = filter_messages(raw_messages, full_chat, cutoff)
    return empty_filtered_outcome(filtered) if filtered[:kept].empty?

    import_filtered_chat(
      full_chat: full_chat, phone: phone, channel: channel, overlap_channel: overlap_channel,
      existing_contact: existing_contact, existing_conversation: existing_conversation, filtered: filtered
    )
  end

  def import_filtered_chat(ctx)
    selection = build_selection(ctx[:full_chat], ctx[:filtered][:kept], ctx[:phone], ctx[:channel])
    timestamps = UmblerImport::SummaryBuilder.compute_timestamps(selection)
    existing_source_ids = existing_conversation_source_ids(ctx[:existing_conversation])
    mapped_messages, uploaded_blobs = @preparer.prepare(
      selection: selection, fallback_time: timestamps[:chat_created_at], existing_source_ids: existing_source_ids
    )
    return build_dry_run_outcome(ctx, mapped_messages, existing_source_ids) if @config[:dry_run]

    persist_chat(ctx, selection, timestamps, mapped_messages, uploaded_blobs)
  ensure
    UmblerImport::MessagePreparer.purge_unattached_blobs(uploaded_blobs) if uploaded_blobs
  end

  def persist_chat(ctx, selection, timestamps, mapped_messages, uploaded_blobs)
    label_applier = build_label_applier(ctx[:full_chat])
    outcome = build_record_writer(overlap_channel: ctx[:overlap_channel]).write!(
      selection: selection, mapped_messages: mapped_messages,
      label_applier: label_applier, label_resolution: label_applier.resolve(ctx[:full_chat]), timestamps: timestamps
    )
    attached_stats = UmblerImport::MessagePreparer.attached_media_stats(uploaded_blobs)
    build_applied_outcome(ctx, mapped_messages, outcome, attached_stats)
  end

  def build_record_writer(overlap_channel:)
    UmblerImport::RecordWriter.new(
      account: @account, inbox: @inbox, batch_id: @config[:batch_id], require_new_contact: false,
      conversation_status: @config[:conversation_status], merge_into_existing_conversation: true,
      ryze_overlap_channel: overlap_channel, ryze_cutoff_at: @config[:ryze_cutoff_at]
    )
  end

  def build_dry_run_outcome(ctx, mapped_messages, existing_source_ids)
    deduped = mapped_messages.count { |entry| existing_source_ids.include?(entry.source_id) }
    status = classify_dry_run_status(ctx[:existing_conversation], mapped_messages.size - deduped, deduped)
    Outcome.new(
      status: status, contact_created: ctx[:existing_contact].nil?, messages_total: mapped_messages.size,
      messages_imported: 0, messages_deduped: deduped, messages_skipped_ryze_overlap: ctx[:filtered][:skipped_overlap],
      **summarize_media(mapped_messages, bytes: 0)
    )
  end

  def classify_dry_run_status(existing_conversation, new_count, deduped)
    return :skipped_already_imported if existing_conversation && new_count.zero? && deduped.positive?
    return :merged if existing_conversation

    :created
  end

  def build_applied_outcome(ctx, mapped_messages, write_outcome, attached_stats)
    total_overlap = ctx[:filtered][:skipped_overlap] + write_outcome.skipped_ryze_overlap_count.to_i
    Outcome.new(
      status: classify_applied_status(write_outcome), contact_created: write_outcome.contact_created == true,
      messages_total: mapped_messages.size, messages_imported: write_outcome.imported_count,
      messages_deduped: write_outcome.deduped_count, messages_skipped_ryze_overlap: total_overlap,
      **summarize_media(mapped_messages, bytes: attached_stats[:bytes], downloaded_override: attached_stats[:count])
    )
  end

  def classify_applied_status(write_outcome)
    return :created if write_outcome.conversation_created
    if write_outcome.imported_count.zero? && write_outcome.deduped_count.zero? && write_outcome.skipped_ryze_overlap_count.to_i.positive?
      return :skipped_ryze_overlap
    end
    return :skipped_already_imported if write_outcome.imported_count.zero? && write_outcome.deduped_count.positive?

    :merged
  end

  def summarize_media(mapped_messages, bytes:, downloaded_override: nil)
    results = mapped_messages.filter_map(&:media_result)
    {
      media_total: results.size,
      media_downloaded: downloaded_override.nil? ? results.count(&:downloaded?) : downloaded_override,
      media_fallback: results.count(&:fallback?),
      media_bytes: bytes
    }
  end

  def lookup_existing_records(phone, chat_id)
    contact = UmblerImport::PhoneMatcher.resolve_existing_contact(@account, phone, inbox: @inbox)
    conversation = @conversation_merger.find_existing(contact: contact, umbler_chat_id: chat_id, merge_existing: true)
    [contact, conversation]
  end

  def existing_conversation_source_ids(conversation)
    return Set.new unless conversation

    conversation.messages.where.not(source_id: nil).pluck(:source_id).to_set
  end

  def filter_messages(raw_messages, full_chat, cutoff)
    fallback_time = UmblerImport::RyzeOverlapGuard.parse_time(full_chat['createdAtUTC'])
    explicit_until = @config[:explicit_until] ? @config[:until_at] : nil
    UmblerImport::RyzeOverlapGuard.filter_raw_messages(
      raw_messages, cutoff: cutoff, until_at: explicit_until, fallback_time: fallback_time
    )
  end

  def empty_filtered_outcome(filtered)
    return skip_outcome(:skipped_ryze_overlap, messages_skipped_ryze_overlap: filtered[:skipped_overlap]) if filtered[:skipped_overlap].positive?

    skip_outcome(:skipped_out_of_window)
  end

  def build_selection(chat, messages, phone, channel)
    UmblerImport::ChatSelector::Selection.new(
      chat: chat, messages: messages, phone_number: phone, channel: channel, selection_mode: :bulk
    )
  end

  def build_label_applier(chat)
    tags_present = Array(chat['tags']).any? || Array(chat.dig('contact', 'tags')).any?
    UmblerImport::LabelApplier.new(account: @account, catalog: tags_present ? @client.label_catalog : {})
  end

  def after_explicit_until?(chat_hash)
    return false unless @config[:explicit_until]

    created_at = UmblerImport::RyzeOverlapGuard.parse_time(chat_hash['createdAtUTC'])
    created_at.present? && created_at > @config[:until_at]
  end

  def group_contact?(contact)
    return false unless contact.is_a?(Hash)

    contact_type = contact['contactType'].to_s
    return true if contact_type.present? && contact_type != 'DirectMessage'

    contact['phoneNumber'].to_s.end_with?('@g.us')
  end

  def skip_outcome(status, messages_skipped_ryze_overlap: 0)
    Outcome.new(
      status: status, contact_created: false, messages_total: 0, messages_imported: 0,
      messages_deduped: 0, messages_skipped_ryze_overlap: messages_skipped_ryze_overlap,
      media_total: 0, media_downloaded: 0, media_fallback: 0, media_bytes: 0
    )
  end
end
