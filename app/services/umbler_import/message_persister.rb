class UmblerImport::MessagePersister
  BATCH_SIZE = 250

  def persist!(conversation:, contact:, mapped_messages:)
    source_ids = mapped_messages.map(&:source_id)
    existing_by_source_id = conversation.messages.where(source_id: source_ids).pluck(:source_id, :id).to_h
    new_entries = mapped_messages.reject { |entry| existing_by_source_id.key?(entry.source_id) }
    deduped_count = mapped_messages.size - new_entries.size

    inserted_by_source_id = insert_message_batches!(conversation, contact, new_entries)
    all_by_source_id = existing_by_source_id.merge(inserted_by_source_id)
    link_in_reply_to!(new_entries, all_by_source_id)
    insert_attachments!(new_entries, inserted_by_source_id)

    [new_entries.size, deduped_count]
  end

  private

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

    attachment_rows = attachable.map do |entry|
      entry.attachment_attributes.merge(message_id: id_by_source_id.fetch(entry.source_id))
    end
    # Bypass Attachment callbacks (Enterprise AudioTranscriptionJob, broadcast_message_update_for_audio, Ryze::AudioTranscription).
    result = Attachment.insert_all!(attachment_rows, returning: %w[id]) # rubocop:disable Rails/SkipsModelValidations
    attachment_ids = result.rows.map(&:first)

    storage_rows = attachable.zip(attachment_ids).map do |entry, attachment_id|
      {
        name: 'file', record_type: 'Attachment', record_id: attachment_id,
        blob_id: entry.blob.id, created_at: entry.attributes[:created_at]
      }
    end
    # Bypass ActiveStorage::Attachment after_create_commit (AnalyzeJob / MirrorJob).
    ActiveStorage::Attachment.insert_all!(storage_rows) # rubocop:disable Rails/SkipsModelValidations
  end
end
