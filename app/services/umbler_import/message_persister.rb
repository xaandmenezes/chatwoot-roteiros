class UmblerImport::MessagePersister
  BATCH_SIZE = 250
  LOOKUP_SLICE_SIZE = 1_000

  def persist!(conversation:, contact:, mapped_messages:)
    return [0, 0] if mapped_messages.empty?

    existing_by_source_id = load_existing_source_ids(conversation, mapped_messages)
    new_entries = mapped_messages.reject { |entry| existing_by_source_id.key?(entry.source_id) }
    deduped_count = mapped_messages.size - new_entries.size

    inserted_by_source_id = insert_message_batches!(conversation, contact, new_entries)
    all_by_source_id = existing_by_source_id.merge(inserted_by_source_id)
    link_in_reply_to!(new_entries, all_by_source_id)
    insert_attachments!(new_entries, inserted_by_source_id)

    [new_entries.size, deduped_count]
  end

  private

  def load_existing_source_ids(conversation, mapped_messages)
    source_ids = mapped_messages.map(&:source_id)
    reply_source_ids = mapped_messages.filter_map { |entry| "umbler:#{entry.in_reply_to_umbler_id}" if entry.in_reply_to_umbler_id.present? }
    lookup_ids = (source_ids + reply_source_ids).uniq

    lookup_ids.each_slice(LOOKUP_SLICE_SIZE).with_object({}) do |slice, acc|
      conversation.messages.where(source_id: slice).pluck(:source_id, :id).each { |sid, id| acc[sid] = id }
    end
  end

  def insert_message_batches!(conversation, contact, entries)
    inserted_by_source_id = {}
    entries.each_slice(BATCH_SIZE) do |slice|
      rows = slice.map { |entry| finalize_message_row(entry, conversation, contact) }
      # Bypass Message callbacks, Liquidable, ConversationMonitors, SendReplyJob, webhooks, and broadcasts.
      result = Message.insert_all!(rows, returning: %w[id source_id]) # rubocop:disable Rails/SkipsModelValidations
      result.rows.each { |id, source_id| inserted_by_source_id[source_id] = id }
    end
    inserted_by_source_id
  end

  def finalize_message_row(entry, conversation, contact)
    row = entry.attributes.merge(conversation_id: conversation.id)
    row[:sender_id] = contact.id if entry.direction == :incoming
    row
  end

  def link_in_reply_to!(entries, id_by_source_id)
    entries.each do |entry|
      next if entry.in_reply_to_umbler_id.blank?

      target_id = id_by_source_id["umbler:#{entry.in_reply_to_umbler_id}"]
      message_id = id_by_source_id[entry.source_id]
      next unless target_id && message_id

      updated_attrs = entry.attributes[:content_attributes].merge('in_reply_to' => target_id)
      Message.where(id: message_id).update_all(content_attributes: updated_attrs) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def insert_attachments!(entries, id_by_source_id)
    attachable = entries.select { |entry| entry.attachment_attributes.present? && entry.blob.present? }
    return if attachable.empty?

    attachable.each_slice(BATCH_SIZE) { |slice| insert_attachment_slice!(slice, id_by_source_id) }
  end

  def insert_attachment_slice!(slice, id_by_source_id)
    attachment_rows = slice.map { |entry| entry.attachment_attributes.merge(message_id: id_by_source_id.fetch(entry.source_id)) }
    # Bypass Attachment callbacks (Enterprise AudioTranscriptionJob, broadcast_message_update_for_audio, Ryze::AudioTranscription).
    result = Attachment.insert_all!(attachment_rows, returning: %w[id]) # rubocop:disable Rails/SkipsModelValidations
    attachment_ids = result.rows.map(&:first)

    storage_rows = slice.zip(attachment_ids).map do |entry, attachment_id|
      { name: 'file', record_type: 'Attachment', record_id: attachment_id, blob_id: entry.blob.id, created_at: entry.attributes[:created_at] }
    end
    # Bypass ActiveStorage::Attachment after_create_commit (AnalyzeJob / MirrorJob).
    ActiveStorage::Attachment.insert_all!(storage_rows) # rubocop:disable Rails/SkipsModelValidations
  end
end
