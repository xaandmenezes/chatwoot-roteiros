class UmblerImport::PilotRollback
  CONVERSATION_ACTIVITY_MODELS = [Psr::SalesTask, Psr::ConversationStageTransition, Psr::ConversationRecap, Psr::ConversationAttribution].freeze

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
    if @dry_run
      plan = build_plan(lock: false)
      return build_result(plan, blobs_purged: plan[:orphan_blob_ids].size)
    end

    plan = execute_transactional_rollback!
    blobs_purged = purge_orphan_blobs!(plan[:candidate_blob_ids])
    build_result(plan, blobs_purged: blobs_purged)
  end

  private

  def validate!
    raise ArgumentError, 'account is required' unless @account.is_a?(Account)
    raise ArgumentError, 'batch_id is required' if @batch_id.blank?
  end

  def execute_transactional_rollback!
    ActiveRecord::Base.transaction do
      plan = build_plan(lock: true)
      delete_messages_and_attachments!(plan)
      delete_conversations!(plan)
      delete_contacts_and_inboxes!(plan)
      plan
    end
  end

  def build_plan(lock:)
    locked_conversation_ids = fetch_batch_ids(batch_conversations_scope, lock: lock)
    locked_contact_ids = fetch_batch_ids(batch_contacts_scope, lock: lock)
    message_ids = batch_messages_scope.pluck(:id)
    attachment_ids = Attachment.where(account_id: @account.id, message_id: message_ids).pluck(:id)
    candidate_blob_ids = active_storage_attachments_for(attachment_ids).distinct.pluck(:blob_id)
    conversation_ids, preserved_conversations = partition_conversations(locked_conversation_ids, message_ids)
    contact_ids, preserved_contacts = partition_contacts(locked_contact_ids, conversation_ids, message_ids)
    contact_inbox_ids = removable_contact_inbox_ids(conversation_ids, contact_ids)

    assemble_plan(
      message_ids: message_ids, attachment_ids: attachment_ids, candidate_blob_ids: candidate_blob_ids,
      conversation_ids: conversation_ids, preserved_conversations: preserved_conversations,
      contact_inbox_ids: contact_inbox_ids, contact_ids: contact_ids, preserved_contacts: preserved_contacts
    )
  end

  def assemble_plan(details)
    details.merge(orphan_blob_ids: orphan_blob_ids_for(details[:candidate_blob_ids], details[:attachment_ids]))
  end

  def fetch_batch_ids(scope, lock:)
    ordered = scope.order(:id)
    ordered = ordered.lock if lock
    ordered.pluck(:id)
  end

  def delete_messages_and_attachments!(plan)
    active_storage_attachments_for(plan[:attachment_ids]).delete_all if plan[:attachment_ids].any?
    Attachment.where(id: plan[:attachment_ids]).delete_all if plan[:attachment_ids].any?
    Message.reorder(nil).where(id: plan[:message_ids]).delete_all if plan[:message_ids].any?
  end

  def delete_conversations!(plan)
    return if plan[:conversation_ids].empty?

    ActsAsTaggableOn::Tagging.where(taggable_type: 'Conversation', taggable_id: plan[:conversation_ids]).find_each(&:destroy!)
    Conversation.where(id: plan[:conversation_ids]).delete_all
  end

  def delete_contacts_and_inboxes!(plan)
    ContactInbox.where(id: plan[:contact_inbox_ids]).delete_all if plan[:contact_inbox_ids].any?
    return if plan[:contact_ids].empty?

    ActsAsTaggableOn::Tagging.where(taggable_type: 'Contact', taggable_id: plan[:contact_ids]).find_each(&:destroy!)
    Contact.where(id: plan[:contact_ids]).delete_all
  end

  def purge_orphan_blobs!(candidate_blob_ids)
    purged = 0
    ActiveStorage::Blob.where(id: candidate_blob_ids).find_each do |blob|
      next if ActiveStorage::Attachment.exists?(blob_id: blob.id)

      purged += 1 if purge_single_blob(blob)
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

  def partition_conversations(batch_conversation_ids, batch_message_ids)
    return [[], []] if batch_conversation_ids.empty?

    preserved = Message.reorder(nil).where(account_id: @account.id, conversation_id: batch_conversation_ids)
                       .where.not(id: batch_message_ids).distinct.pluck(:conversation_id)
    CONVERSATION_ACTIVITY_MODELS.each do |model|
      preserved.concat(model.where(account_id: @account.id, conversation_id: batch_conversation_ids).distinct.pluck(:conversation_id))
    end
    preserved.uniq!
    [batch_conversation_ids - preserved, preserved]
  end

  def partition_contacts(batch_contact_ids, removable_conversation_ids, batch_message_ids)
    return [[], []] if batch_contact_ids.empty?

    preserved = preserved_contact_ids(batch_contact_ids, removable_conversation_ids, batch_message_ids)
    [batch_contact_ids - preserved, preserved]
  end

  def preserved_contact_ids(batch_contact_ids, removable_conversation_ids, batch_message_ids)
    with_other_conversations = Conversation.where(account_id: @account.id, contact_id: batch_contact_ids)
                                           .where.not(id: removable_conversation_ids).distinct.pluck(:contact_id)
    with_other_messages = Message.reorder(nil).where(account_id: @account.id, sender_type: 'Contact', sender_id: batch_contact_ids)
                                 .where.not(id: batch_message_ids).distinct.pluck(:sender_id)
    with_notes = Note.where(account_id: @account.id, contact_id: batch_contact_ids).distinct.pluck(:contact_id)
    with_tasks = Psr::SalesTask.where(account_id: @account.id, contact_id: batch_contact_ids).distinct.pluck(:contact_id)
    (with_other_conversations + with_other_messages + with_notes + with_tasks).uniq
  end

  def removable_contact_inbox_ids(removable_conversation_ids, removable_contact_ids)
    return [] if removable_contact_ids.empty?

    candidates = ContactInbox.where(contact_id: removable_contact_ids).pluck(:id)
    return [] if candidates.empty?

    in_use = Conversation.where(contact_inbox_id: candidates)
                         .where.not(id: removable_conversation_ids)
                         .distinct
                         .pluck(:contact_inbox_id)
    candidates - in_use
  end

  def orphan_blob_ids_for(candidate_blob_ids, attachment_ids)
    return [] if candidate_blob_ids.empty?

    batch_as_ids = active_storage_attachments_for(attachment_ids).pluck(:id)
    still_referenced = ActiveStorage::Attachment.where(blob_id: candidate_blob_ids)
                                                .where.not(id: batch_as_ids)
                                                .distinct
                                                .pluck(:blob_id)
    candidate_blob_ids - still_referenced
  end

  def active_storage_attachments_for(attachment_ids)
    ActiveStorage::Attachment.where(record_type: 'Attachment', name: 'file', record_id: attachment_ids)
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
    Arel::Nodes::InfixOperation.new(
      '->>',
      table[:additional_attributes],
      Arel::Nodes.build_quoted('umbler_import_batch_id')
    ).eq(@batch_id)
  end

  def build_result(plan, blobs_purged:)
    Result.new(
      dry_run: @dry_run,
      account_id: @account.id,
      batch_id: @batch_id,
      messages_deleted: plan[:message_ids].size,
      attachments_deleted: plan[:attachment_ids].size,
      blobs_purged: blobs_purged,
      conversations_deleted: plan[:conversation_ids].size,
      conversations_preserved_with_other_messages: plan[:preserved_conversations].size,
      contact_inboxes_deleted: plan[:contact_inbox_ids].size,
      contacts_deleted: plan[:contact_ids].size,
      contacts_preserved_with_other_conversations: plan[:preserved_contacts].size
    )
  end
end
