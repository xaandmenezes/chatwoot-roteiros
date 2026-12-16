module ActionCableListener::ConversationBroadcasts
  include Events::Types

  def conversation_whatsapp_group_classification_changed(event)
    broadcast_whatsapp_group_classification_changed(event.data.fetch(:inbox))
  end

  private

  def notify_previous_assignee(event)
    conversation = event.data.fetch(:conversation)
    previous_id = event.data[:changed_attributes]&.dig('assignee_id', 0)
    return unless previous_id

    if Conversations::AssignmentAccess.enabled?(conversation.inbox)
      notify_previous_assignment_access_assignee(conversation, previous_id)
    elsif Conversations::TeamVisibility.enabled?(conversation.inbox)
      notify_previous_team_visibility_assignee(conversation, previous_id)
    end
  end

  def notify_previous_assignment_access_assignee(conversation, previous_id)
    previous = conversation.account.users.find_by(id: previous_id)
    return unless previous && !Conversations::AssignmentAccess.allowed?(conversation, previous)

    broadcast(conversation.account, [previous.pubsub_token], 'conversation.access_revoked',
              { conversation_id: conversation.display_id })
  end

  def notify_previous_team_visibility_assignee(conversation, previous_id)
    revoked_tokens = Conversations::TeamVisibility.revoked_users(
      conversation,
      previous_assignee_id: previous_id
    ).pluck(:pubsub_token)
    return if revoked_tokens.blank?

    broadcast(conversation.account, revoked_tokens, 'conversation.access_revoked',
              { conversation_id: conversation.display_id, soft: true })
  end

  def notify_revoked_team_members(event)
    conversation = event.data.fetch(:conversation)
    return unless Conversations::TeamVisibility.enabled?(conversation.inbox)

    changed = event.data[:changed_attributes] || {}
    previous_team_id = changed.dig('team_id', 0)
    previous_assignee_id = changed.dig('assignee_id', 0)
    return if previous_team_id.blank? && previous_assignee_id.blank?

    revoked_tokens = Conversations::TeamVisibility.revoked_users(
      conversation,
      previous_team_id: previous_team_id,
      previous_assignee_id: previous_assignee_id
    ).pluck(:pubsub_token)
    return if revoked_tokens.blank?

    broadcast(conversation.account, revoked_tokens, 'conversation.access_revoked',
              { conversation_id: conversation.display_id, soft: true })
  end

  def broadcast_contact_group_classification_changed(contact)
    inbox = Ryze::GroupConversations.inbox_for_contact_change(contact)
    pilot_id = Conversations::AssignmentAccess.inbox_id
    targets = [inbox]
    targets << Ryze::GroupConversations.inbox_for_contact_change(contact, inbox_id: pilot_id) if pilot_id && pilot_id != inbox&.id
    targets.compact.each { |target| broadcast_whatsapp_group_classification_changed(target) }
  end

  def broadcast_whatsapp_group_classification_changed(inbox)
    account = inbox.account
    broadcast(account, user_tokens(account, inbox.members), CONVERSATION_WHATSAPP_GROUP_CLASSIFICATION_CHANGED, { inbox_id: inbox.id })
  end

  def broadcast_to_inbox_members(event, event_name, **metadata)
    conversation, account = extract_conversation_and_account(event)

    broadcast(account, user_tokens(account, conversation.inbox.members), event_name, conversation.push_event_data.merge(metadata),
              conversation: conversation)
  end

  def add_contact_labels(data, account, conversation)
    data.merge(contact_labels: Conversations::ContactLabels.for_conversation(account, conversation))
  end

  def broadcast_conversation_event(conversation, event_name)
    widget_tokens, client_tokens = split_contact_tokens(session_contact_inboxes(conversation.contact_inbox))
    # The web widget has no handler for conversation.updated
    widget_tokens = [] if event_name == CONVERSATION_UPDATED

    account = conversation.account
    tokens = inbox_user_tokens(conversation)
    data = conversation.push_event_data
    if tokens.present? && (event_name == CONVERSATION_CREATED || data.key?(:whatsapp_group))
      # Contact labels and group classification belong to the dashboard payload.
      broadcast(account, client_tokens, event_name, data.except(:whatsapp_group))
      data = add_contact_labels(data, account, conversation) if event_name == CONVERSATION_CREATED
    else
      tokens += client_tokens
      data = data.except(:whatsapp_group) if data.key?(:whatsapp_group)
    end

    broadcast(account, tokens, event_name, data, widget: { tokens: widget_tokens, data: conversation.widget_push_event_data },
                                                 conversation: conversation, contact_tokens: client_tokens)
  end
end
