class Conversations::WhatsappGroupsSummary
  def initialize(account:, user:)
    @account = account
    @user = user
  end

  def perform
    inbox = Ryze::GroupConversations.inbox(@account)
    return empty_summary unless inbox

    visible_groups = accessible_open_groups(inbox)
    unread_scope = visible_groups.with_unread_incoming
    unread_count = unread_scope.count
    latest = latest_conversation(unread_scope, visible_groups)

    {
      unread_groups_count: unread_count,
      latest_group: latest ? serialize_group(latest) : nil
    }
  end

  private

  def empty_summary
    { unread_groups_count: 0, latest_group: nil }
  end

  def accessible_open_groups(inbox)
    base = @account.conversations.where(inbox_id: inbox.id).open
    permitted = Conversations::PermissionFilterService.new(base, @user, @account).perform
    Ryze::GroupConversations.filter(permitted, account: @account, scope: 'groups')
  end

  def latest_conversation(unread_scope, visible_groups)
    ordered_unread = unread_scope.includes(:contact, :contact_inbox).reorder(last_activity_at: :desc, id: :desc).first
    return ordered_unread if ordered_unread

    visible_groups.includes(:contact, :contact_inbox).reorder(last_activity_at: :desc, id: :desc).first
  end

  def serialize_group(conversation)
    {
      id: conversation.display_id,
      inbox_id: conversation.inbox_id,
      name: group_name(conversation),
      last_activity_at: conversation.last_activity_at.to_i,
      unread_count: conversation.unread_incoming_messages.count,
      last_message: serialize_last_message(conversation)
    }
  end

  def group_name(conversation)
    contact = conversation.contact
    return safe_contact_name(contact) if contact&.name.present?

    source_id = conversation.contact_inbox&.source_id
    can_view_phone? ? source_id : Contacts::PiiRedactor.redact_source_id(source_id)
  end

  def safe_contact_name(contact)
    return contact.name if can_view_phone?

    Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number)
  end

  def serialize_last_message(conversation)
    message = latest_non_activity_message(conversation)
    return nil unless message

    data = message.push_event_data
    data = message.agent_view_data(data, conversation: conversation, viewer: @user) if @user.is_a?(User)
    can_view_phone? ? data : Contacts::PiiRedactor.redact_message_hash(data)
  end

  def latest_non_activity_message(conversation)
    conversation.messages
                .where(account_id: @account.id)
                .non_activity_messages
                .includes(attachments: { file_attachment: :blob })
                .reorder(created_at: :desc, id: :desc)
                .first
  end

  def can_view_phone?
    return @can_view_phone if defined?(@can_view_phone)

    @can_view_phone = Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
  end
end
