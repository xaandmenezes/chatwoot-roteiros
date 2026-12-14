class UmblerImport::PilotRollback
  CONVERSATION_ACTIVITY_MODELS = UmblerImport::RollbackPlanner::CONVERSATION_ACTIVITY_MODELS
  CHUNK_SIZE = UmblerImport::RollbackPlanner::CHUNK_SIZE
  BLOB_SLICE_SIZE = UmblerImport::RollbackPlanner::BLOB_SLICE_SIZE

  Result = Struct.new(
    :dry_run, :account_id, :batch_id, :messages_deleted, :attachments_deleted, :blobs_purged,
    :conversations_deleted, :conversations_preserved_with_other_messages,
    :contact_inboxes_deleted, :contacts_deleted, :contacts_preserved_with_other_conversations,
    keyword_init: true
  )

  def initialize(account:, batch_id:, dry_run: true)
    @account = account
    @batch_id = batch_id.to_s.strip
    @dry_run = dry_run
  end

  def perform
    validate!
    @planner = UmblerImport::RollbackPlanner.new(account: @account, batch_id: @batch_id)
    return build_result(@planner.dry_run_counts) if @dry_run

    counts, candidate_blob_ids = execute_chunked_rollback!
    counts[:blobs_purged] = purge_orphan_blobs!(candidate_blob_ids)
    build_result(counts)
  end

  private

  def validate!
    raise ArgumentError, 'account is required' unless @account.is_a?(Account)
    raise ArgumentError, 'batch_id is required' if @batch_id.blank?
  end

  def execute_chunked_rollback!
    targets = @planner.discover_targets
    counts = @planner.empty_counts
    candidate_blob_ids = Set.new
    created_set = targets[:created_conv_ids].to_set

    targets[:all_conv_ids].each_slice(CHUNK_SIZE) { |slice| rollback_conversation_chunk!(slice, created_set, counts, candidate_blob_ids) }
    targets[:contact_ids].each_slice(CHUNK_SIZE) { |slice| rollback_contact_chunk!(slice, counts) }
    [counts, candidate_blob_ids.to_a]
  end

  def rollback_conversation_chunk!(slice, created_set, counts, candidate_blob_ids)
    ActiveRecord::Base.transaction do
      locked_ids = Conversation.where(id: slice).order(:id).lock.pluck(:id)
      next if locked_ids.empty?

      msg_ids, chat_ids_by_conv = collect_chunk_messages(locked_ids)
      att_ids = delete_chunk_messages_and_attachments!(msg_ids, candidate_blob_ids)
      created_slice = locked_ids.select { |id| created_set.include?(id) }
      preserved_created = @planner.preserved_created_conversation_ids(created_slice, check_non_batch_messages: false)
      removable_convs = created_slice - preserved_created
      preserved_convs = (preserved_created + (locked_ids - created_slice)).uniq

      delete_conversations!(removable_convs)
      clean_preserved_conversations_metadata!(preserved_convs, chat_ids_by_conv)
      record_conversation_chunk_counts!(counts, msg_ids.size, att_ids.size, removable_convs.size, preserved_convs.size)
    end
  end

  def collect_chunk_messages(conv_ids)
    msg_ids = []
    chat_ids_by_conv = Hash.new { |hash, key| hash[key] = Set.new }
    chat_expr = Arel::Nodes::InfixOperation.new('->>', Message.arel_table[:additional_attributes], Arel::Nodes.build_quoted('umbler_chat_id'))
    @planner.batch_messages_scope.where(conversation_id: conv_ids).pluck(:id, :conversation_id, chat_expr).each do |msg_id, conv_id, chat_id|
      msg_ids << msg_id
      chat_ids_by_conv[conv_id] << chat_id if chat_id.present?
    end
    [msg_ids, chat_ids_by_conv]
  end

  def delete_chunk_messages_and_attachments!(msg_ids, candidate_blob_ids)
    return [] if msg_ids.empty?

    att_ids = msg_ids.each_slice(BLOB_SLICE_SIZE).flat_map { |slice| Attachment.where(account_id: @account.id, message_id: slice).pluck(:id) }
    att_ids.each_slice(BLOB_SLICE_SIZE) do |slice|
      as_scope = ActiveStorage::Attachment.where(record_type: 'Attachment', name: 'file', record_id: slice)
      candidate_blob_ids.merge(as_scope.distinct.pluck(:blob_id))
      as_scope.delete_all
      Attachment.where(id: slice).delete_all
    end
    msg_ids.each_slice(BLOB_SLICE_SIZE) { |slice| Message.reorder(nil).where(id: slice).delete_all }
    att_ids
  end

  def delete_conversations!(conv_ids)
    return if conv_ids.empty?

    ActsAsTaggableOn::Tagging.where(taggable_type: 'Conversation', taggable_id: conv_ids).delete_all
    Conversation.where(id: conv_ids).delete_all
  end

  def clean_preserved_conversations_metadata!(preserved_ids, chat_ids_by_conv)
    return if preserved_ids.empty?

    remaining_chats_by_conv = load_remaining_umbler_chats(preserved_ids)
    Conversation.where(id: preserved_ids).find_each do |conversation|
      updated = cleaned_conversation_attributes(
        conversation, chat_ids_by_conv[conversation.id], remaining_chats_by_conv[conversation.id]
      )
      next if updated == conversation.additional_attributes

      # Bypass callbacks so rolling back merged batch metadata never triggers live events or jobs.
      conversation.update_columns(additional_attributes: updated) # rubocop:disable Rails/SkipsModelValidations
    end
  end

  def load_remaining_umbler_chats(conv_ids)
    chat_expr = Arel::Nodes::InfixOperation.new('->>', Message.arel_table[:additional_attributes], Arel::Nodes.build_quoted('umbler_chat_id'))
    result = Hash.new { |hash, key| hash[key] = Set.new }
    Message.reorder(nil).where(account_id: @account.id, conversation_id: conv_ids)
           .where(chat_expr.not_eq(nil)).distinct.pluck(:conversation_id, chat_expr).each do |conv_id, chat_id|
      result[conv_id] << chat_id
    end
    result
  end

  def cleaned_conversation_attributes(conversation, batch_chat_ids, remaining_chats)
    attrs = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.deep_dup : {}
    remaining_batches = clean_batch_id_attributes!(attrs)
    clean_chat_id_attributes!(attrs, batch_chat_ids, remaining_chats, no_batches_left: remaining_batches.empty?)
    attrs.delete('umbler_historical_import') if attrs['umbler_historical_import'] == true && remaining_batches.empty? && remaining_chats.empty?
    attrs
  end

  def clean_batch_id_attributes!(attrs)
    remaining_batches = ([attrs['umbler_import_batch_id']] + Array(attrs['umbler_import_batch_ids'])).compact_blank.uniq - [@batch_id]
    remaining_batches.any? ? attrs['umbler_import_batch_ids'] = remaining_batches : attrs.delete('umbler_import_batch_ids')
    if attrs['umbler_import_batch_id'] == @batch_id
      remaining_batches.any? ? attrs['umbler_import_batch_id'] = remaining_batches.first : attrs.delete('umbler_import_batch_id')
    end
    remaining_batches
  end

  def clean_chat_id_attributes!(attrs, batch_chat_ids, remaining_chats, no_batches_left:)
    if no_batches_left && remaining_chats.empty?
      attrs.delete('umbler_imported_chat_ids')
      attrs.delete('umbler_chat_id')
      return
    end
    removable = Array(batch_chat_ids) - remaining_chats.to_a
    prune_chat_id_keys!(attrs, removable) if removable.any?
  end

  def prune_chat_id_keys!(attrs, removable)
    if attrs['umbler_imported_chat_ids'].is_a?(Array)
      kept = attrs['umbler_imported_chat_ids'] - removable
      kept.any? ? attrs['umbler_imported_chat_ids'] = kept : attrs.delete('umbler_imported_chat_ids')
    end
    return unless removable.include?(attrs['umbler_chat_id'])

    fallback = Array(attrs['umbler_imported_chat_ids']).first
    fallback ? attrs['umbler_chat_id'] = fallback : attrs.delete('umbler_chat_id')
  end

  def rollback_contact_chunk!(slice, counts)
    ActiveRecord::Base.transaction do
      locked_ids = Contact.where(id: slice).order(:id).lock.pluck(:id)
      next if locked_ids.empty?

      preserved = @planner.preserved_contact_ids(locked_ids)
      removable_contacts = locked_ids - preserved
      removable_inboxes = @planner.removable_contact_inbox_ids(removable_contacts)

      ContactInbox.where(id: removable_inboxes).delete_all if removable_inboxes.any?
      if removable_contacts.any?
        ActsAsTaggableOn::Tagging.where(taggable_type: 'Contact', taggable_id: removable_contacts).delete_all
        Contact.where(id: removable_contacts).delete_all
      end
      counts[:contact_inboxes_deleted] += removable_inboxes.size
      counts[:contacts_deleted] += removable_contacts.size
      counts[:contacts_preserved_with_other_conversations] += preserved.size
    end
  end

  def purge_orphan_blobs!(candidate_blob_ids)
    purged = 0
    candidate_blob_ids.each_slice(BLOB_SLICE_SIZE) do |slice|
      referenced = ActiveStorage::Attachment.where(blob_id: slice).distinct.pluck(:blob_id).to_set
      orphan_ids = slice - referenced.to_a
      next if orphan_ids.empty?

      ActiveStorage::Blob.where(id: orphan_ids).find_each { |blob| purged += 1 if purge_single_blob(blob) }
    end
    purged
  end

  def purge_single_blob(blob)
    blob.purge
    blob.destroyed?
  rescue StandardError => e
    Rails.logger.warn("Umbler pilot rollback could not purge orphan blob #{blob.id}: #{e.class}")
    false
  end

  def record_conversation_chunk_counts!(counts, msg_count, att_count, removed_convs, preserved_convs)
    counts[:messages_deleted] += msg_count
    counts[:attachments_deleted] += att_count
    counts[:conversations_deleted] += removed_convs
    counts[:conversations_preserved_with_other_messages] += preserved_convs
  end

  def build_result(counts)
    Result.new(dry_run: @dry_run, account_id: @account.id, batch_id: @batch_id, **counts)
  end
end
