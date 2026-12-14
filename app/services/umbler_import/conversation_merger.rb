class UmblerImport::ConversationMerger
  def initialize(account:, inbox:, batch_id:, conversation_status:)
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @conversation_status = conversation_status
  end

  def find_existing(contact:, umbler_chat_id:, merge_existing:)
    by_identifier = @account.conversations.find_by(inbox_id: @inbox.id, identifier: "umbler:#{umbler_chat_id}")
    return by_identifier if by_identifier
    return unless merge_existing && contact

    find_by_imported_chat_id(contact, umbler_chat_id) || find_latest_open_conversation(contact)
  end

  def insert_new!(selection:, contact:, contact_inbox:, timestamps:)
    chat_id = selection.chat.fetch('id')
    attrs = build_conversation_attributes(selection, contact, contact_inbox, "umbler:#{chat_id}", timestamps)
    # Use insert_all! so CONVERSATION_CREATED, auto-assignment, SLA, webhooks, and activity messages never fire.
    id = Conversation.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    Conversation.find(id)
  end

  def update_after_merge!(conversation:, selection:, timestamps:, imported_count:, was_live:)
    updates = {}
    merged_attrs = merged_additional_attributes(conversation, selection, imported_count: imported_count)
    updates[:additional_attributes] = merged_attrs if merged_attrs != conversation.additional_attributes

    if was_live
      updates[:last_activity_at] = timestamps[:last_activity_at] if conversation.last_activity_at.nil? && timestamps[:last_activity_at].present?
    else
      updates.merge!(dormant_timestamp_updates(conversation, timestamps))
    end

    # Use update_columns so Conversation callbacks, broadcasts, webhooks, and PSR jobs never fire.
    conversation.update_columns(updates) if updates.any? # rubocop:disable Rails/SkipsModelValidations
    conversation
  end

  private

  def find_by_imported_chat_id(contact, umbler_chat_id)
    @account.conversations
            .where(inbox_id: @inbox.id, contact_id: contact.id)
            .where(Conversation.arel_table[:additional_attributes].contains({ 'umbler_imported_chat_ids' => [umbler_chat_id] }))
            .order(:id)
            .first
  end

  def find_latest_open_conversation(contact)
    @account.conversations
            .where(inbox_id: @inbox.id, contact_id: contact.id, status: :open)
            .includes(:contact_inbox)
            .order(last_activity_at: :desc, id: :desc)
            .find { |conv| !group_conversation?(conv) }
  end

  def group_conversation?(conversation)
    jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
    source_id = conversation.contact_inbox&.source_id
    [jid, source_id].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
  end

  def build_conversation_attributes(selection, contact, contact_inbox, identifier, timestamps)
    {
      account_id: @account.id, inbox_id: @inbox.id, contact_id: contact.id, contact_inbox_id: contact_inbox.id,
      status: Conversation.statuses.fetch(@conversation_status), assignee_id: nil, waiting_since: nil, identifier: identifier,
      first_reply_created_at: timestamps[:first_reply_at], status_changed_at: timestamps[:last_activity_at],
      last_activity_at: timestamps[:last_activity_at], created_at: timestamps[:chat_created_at],
      updated_at: timestamps[:last_activity_at], additional_attributes: initial_additional_attributes(selection),
      custom_attributes: {}
    }
  end

  def initial_additional_attributes(selection)
    channel = selection.channel.is_a?(Hash) ? selection.channel : {}
    chat_id = selection.chat.fetch('id')
    # Intentionally omit whatsapp_jid and ryze_* keys so Ryze::OutgoingEditEligibility.matching_direct_conversation
    # never raises ActiveRecord::SoleRecordExceeded when a future live conversation is created for this contact.
    {
      'umbler_historical_import' => true,
      'umbler_import_batch_id' => @batch_id,
      'umbler_import_batch_ids' => [@batch_id],
      'umbler_chat_id' => chat_id,
      'umbler_imported_chat_ids' => [chat_id],
      'umbler_channel_id' => channel['id'].to_s.presence,
      'umbler_channel_name' => channel['name'].to_s.presence,
      'umbler_contact_id' => selection.chat.dig('contact', 'id').to_s.presence
    }.compact
  end

  def merged_additional_attributes(conversation, selection, imported_count:)
    existing = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.deep_dup : {}
    chat_ids = merge_unique_ids(existing['umbler_imported_chat_ids'], existing['umbler_chat_id'], selection.chat.fetch('id'))
    batch_ids = merge_unique_ids(existing['umbler_import_batch_ids'], existing['umbler_import_batch_id'], imported_count.positive? ? @batch_id : nil)

    existing['umbler_imported_chat_ids'] = chat_ids if chat_ids.any?
    existing['umbler_import_batch_ids'] = batch_ids if batch_ids.any?
    existing
  end

  def merge_unique_ids(existing_list, *extras)
    (Array(existing_list) + extras).compact_blank.uniq
  end

  def dormant_timestamp_updates(conversation, timestamps)
    updates = {}
    assign_if_changed(updates, conversation, :created_at, [conversation.created_at, timestamps[:chat_created_at]].compact.min)
    latest_activity = [conversation.last_activity_at, timestamps[:last_activity_at]].compact.max
    assign_if_changed(updates, conversation, :last_activity_at, latest_activity)
    assign_if_changed(updates, conversation, :updated_at, [conversation.updated_at, latest_activity].compact.max)
    assign_if_changed(updates, conversation, :first_reply_created_at, [conversation.first_reply_created_at, timestamps[:first_reply_at]].compact.min)
    updates
  end

  def assign_if_changed(updates, record, column, value)
    updates[column] = value if value && value != record.public_send(column)
  end
end
