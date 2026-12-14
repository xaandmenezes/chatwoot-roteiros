class UmblerImport::RollbackPlanner
  CONVERSATION_ACTIVITY_MODELS = [Psr::SalesTask, Psr::ConversationStageTransition, Psr::ConversationRecap, Psr::ConversationAttribution].freeze
  CHUNK_SIZE = 200
  BLOB_SLICE_SIZE = 500

  def initialize(account:, batch_id:)
    @account = account
    @batch_id = batch_id
  end

  def discover_targets
    created_conv_ids = batch_conversations_scope.order(:id).pluck(:id)
    merged_conv_ids = merged_conversation_ids(created_conv_ids)
    {
      created_conv_ids: created_conv_ids,
      merged_conv_ids: merged_conv_ids,
      all_conv_ids: (created_conv_ids + merged_conv_ids).uniq.sort,
      contact_ids: batch_contacts_scope.order(:id).pluck(:id)
    }
  end

  def dry_run_counts
    targets = discover_targets
    counts = empty_counts
    blob_ref_counts = Hash.new(0)
    created_set = targets[:created_conv_ids].to_set
    removable_conv_ids = []

    targets[:all_conv_ids].each_slice(CHUNK_SIZE) do |slice|
      accumulate_dry_run_conversation_chunk!(slice, created_set, counts, blob_ref_counts, removable_conv_ids)
    end
    accumulate_dry_run_contacts!(targets[:contact_ids], removable_conv_ids.to_set, counts)
    counts[:blobs_purged] = count_orphan_blobs(blob_ref_counts)
    counts
  end

  def batch_messages_scope
    @account.messages.reorder(nil).where(batch_id_condition(Message.arel_table))
  end

  def batch_conversations_scope
    @account.conversations.where(batch_id_condition(Conversation.arel_table))
  end

  def batch_contacts_scope
    @account.contacts.where(batch_id_condition(Contact.arel_table))
  end

  def batch_id_condition(table)
    Arel::Nodes::InfixOperation.new('->>', table[:additional_attributes], Arel::Nodes.build_quoted('umbler_import_batch_id')).eq(@batch_id)
  end

  def not_batch_id_condition(table)
    Arel::Nodes::InfixOperation.new('->>', table[:additional_attributes], Arel::Nodes.build_quoted('umbler_import_batch_id'))
                               .is_distinct_from(@batch_id)
  end

  def preserved_created_conversation_ids(created_slice, check_non_batch_messages:)
    return [] if created_slice.empty?

    msg_scope = Message.reorder(nil).where(account_id: @account.id, conversation_id: created_slice)
    msg_scope = msg_scope.where(not_batch_id_condition(Message.arel_table)) if check_non_batch_messages
    preserved = msg_scope.distinct.pluck(:conversation_id).to_set
    CONVERSATION_ACTIVITY_MODELS.each do |model|
      preserved.merge(model.where(account_id: @account.id, conversation_id: created_slice).distinct.pluck(:conversation_id))
    end
    preserved.to_a
  end

  def preserved_contact_ids(contact_slice, removable_conv_set: nil, check_non_batch_messages: false)
    return [] if contact_slice.empty?

    preserved = contacts_with_remaining_conversations(contact_slice, removable_conv_set)
    msg_scope = Message.reorder(nil).where(account_id: @account.id, sender_type: 'Contact', sender_id: contact_slice)
    msg_scope = msg_scope.where(not_batch_id_condition(Message.arel_table)) if check_non_batch_messages
    preserved.merge(msg_scope.distinct.pluck(:sender_id))
    preserved.merge(Note.where(account_id: @account.id, contact_id: contact_slice).distinct.pluck(:contact_id))
    preserved.merge(Psr::SalesTask.where(account_id: @account.id, contact_id: contact_slice).distinct.pluck(:contact_id))
    preserved.to_a
  end

  def removable_contact_inbox_ids(removable_contact_ids, removable_conv_set: nil)
    return [] if removable_contact_ids.empty?

    candidates = ContactInbox.where(contact_id: removable_contact_ids).pluck(:id)
    return [] if candidates.empty?

    in_use = if removable_conv_set
               Conversation.where(contact_inbox_id: candidates).pluck(:contact_inbox_id, :id)
                           .filter_map { |ci_id, conv_id| ci_id unless removable_conv_set.include?(conv_id) }.uniq
             else
               Conversation.where(contact_inbox_id: candidates).distinct.pluck(:contact_inbox_id)
             end
    candidates - in_use
  end

  def empty_counts
    {
      messages_deleted: 0, attachments_deleted: 0, blobs_purged: 0,
      conversations_deleted: 0, conversations_preserved_with_other_messages: 0,
      contact_inboxes_deleted: 0, contacts_deleted: 0, contacts_preserved_with_other_conversations: 0
    }
  end

  private

  def merged_conversation_ids(created_ids)
    from_messages = batch_messages_scope.distinct.pluck(:conversation_id)
    from_attrs = @account.conversations
                         .where(Conversation.arel_table[:additional_attributes].contains({ 'umbler_import_batch_ids' => [@batch_id] }))
                         .pluck(:id)
    ((from_messages + from_attrs).uniq - created_ids).sort
  end

  def accumulate_dry_run_conversation_chunk!(slice, created_set, counts, blob_ref_counts, removable_conv_ids)
    msg_ids = batch_messages_scope.where(conversation_id: slice).pluck(:id)
    att_ids = msg_ids.each_slice(BLOB_SLICE_SIZE).flat_map { |m_slice| Attachment.where(account_id: @account.id, message_id: m_slice).pluck(:id) }
    accumulate_blob_refs!(att_ids, blob_ref_counts) if att_ids.any?

    created_slice = slice.select { |id| created_set.include?(id) }
    preserved_created = preserved_created_conversation_ids(created_slice, check_non_batch_messages: true)
    removable = created_slice - preserved_created
    removable_conv_ids.concat(removable)
    add_conv_chunk_counts!(counts, msg_ids.size, att_ids.size, removable.size, preserved_created.size + slice.size - created_slice.size)
  end

  def add_conv_chunk_counts!(counts, msg_count, att_count, removed_convs, preserved_convs)
    counts[:messages_deleted] += msg_count
    counts[:attachments_deleted] += att_count
    counts[:conversations_deleted] += removed_convs
    counts[:conversations_preserved_with_other_messages] += preserved_convs
  end

  def accumulate_blob_refs!(att_ids, blob_ref_counts)
    att_ids.each_slice(BLOB_SLICE_SIZE) do |slice|
      ActiveStorage::Attachment.where(record_type: 'Attachment', name: 'file', record_id: slice).pluck(:blob_id).each do |blob_id|
        blob_ref_counts[blob_id] += 1
      end
    end
  end

  def accumulate_dry_run_contacts!(contact_ids, removable_conv_set, counts)
    contact_ids.each_slice(CHUNK_SIZE) do |slice|
      preserved = preserved_contact_ids(slice, removable_conv_set: removable_conv_set, check_non_batch_messages: true)
      removable = slice - preserved
      counts[:contacts_deleted] += removable.size
      counts[:contacts_preserved_with_other_conversations] += preserved.size
      counts[:contact_inboxes_deleted] += removable_contact_inbox_ids(removable, removable_conv_set: removable_conv_set).size
    end
  end

  def contacts_with_remaining_conversations(contact_slice, removable_conv_set)
    return Conversation.where(account_id: @account.id, contact_id: contact_slice).distinct.pluck(:contact_id).to_set unless removable_conv_set

    Conversation.where(account_id: @account.id, contact_id: contact_slice).pluck(:contact_id, :id)
                .filter_map { |cid, conv_id| cid unless removable_conv_set.include?(conv_id) }.to_set
  end

  def count_orphan_blobs(blob_ref_counts)
    return 0 if blob_ref_counts.empty?

    orphans = 0
    blob_ref_counts.keys.each_slice(BLOB_SLICE_SIZE) do |slice|
      total_refs = ActiveStorage::Attachment.where(blob_id: slice).group(:blob_id).count
      orphans += slice.count { |blob_id| total_refs.fetch(blob_id, 0) <= blob_ref_counts[blob_id] }
    end
    orphans
  end
end
