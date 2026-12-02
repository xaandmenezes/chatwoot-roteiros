class ActionCableListener < BaseListener
  include Events::Types
  include ActionCableListener::Delivery
  include ActionCableListener::ConversationBroadcasts
  include ActionCableListener::MessageBroadcasts
  include ActionCableListener::InternalChatBroadcasts

  def inbox_member_access_changed(event)
    inbox, user = event.data.values_at(:inbox, :user)
    broadcast(inbox.account, [user.pubsub_token], INBOX_MEMBER_ACCESS_CHANGED, { inbox_id: inbox.id })
  end

  def notification_created(event)
    notification, account, unread_count, count = extract_notification_and_account(event)
    tokens = [event.data[:notification].user.pubsub_token]
    audiences = notification.primary_actor.is_a?(Conversation) ? { conversation: notification.conversation } : {}
    broadcast(account, tokens, NOTIFICATION_CREATED,
              { notification: notification.push_event_data, unread_count: unread_count, count: count },
              **audiences)
  end

  def notification_updated(event)
    notification, account, unread_count, count = extract_notification_and_account(event)
    tokens = [event.data[:notification].user.pubsub_token]
    audiences = notification.primary_actor.is_a?(Conversation) ? { conversation: notification.conversation } : {}
    broadcast(account, tokens, NOTIFICATION_UPDATED,
              { notification: notification.push_event_data, unread_count: unread_count, count: count },
              **audiences)
  end

  def notification_deleted(event)
    notification_data = event.data[:notification_data]

    user = User.find_by(id: notification_data[:user_id])
    account = Account.find_by(id: notification_data[:account_id])
    return if user.blank? || account.blank?

    notification_finder = NotificationFinder.new(user, account)
    tokens = [user.pubsub_token]
    broadcast(account, tokens, NOTIFICATION_DELETED, {
                notification: { id: notification_data[:id] },
                unread_count: notification_finder.unread_count,
                count: notification_finder.count
              })
  end

  def account_cache_invalidated(event)
    account = event.data[:account]
    tokens = user_tokens(account, account.agents)

    broadcast(account, tokens, ACCOUNT_CACHE_INVALIDATED, {
                cache_keys: event.data[:cache_keys]
              })
  end

  def message_created(event)
    broadcast_message_event(event.data[:message], MESSAGE_CREATED)
  end

  def message_updated(event)
    broadcast_message_event(event.data[:message], MESSAGE_UPDATED, previous_changes: event.data[:previous_changes])
  end

  def message_ryze_reactions_changed(event)
    conversation = event.data.fetch(:message).conversation
    tokens = Ryze::ReactionRecipients.new(conversation).tokens
    broadcast(conversation.account, tokens, event.name, event.data.fetch(:payload), conversation: conversation)
  end

  def message_ryze_reaction_echo_removed(event)
    conversation = event.data.fetch(:conversation)
    tokens = Ryze::ReactionRecipients.new(conversation).tokens
    broadcast(conversation.account, tokens, event.name, event.data.fetch(:payload), conversation: conversation)
  end

  def first_reply_created(event)
    message, account = extract_message_and_account(event)
    conversation = message.conversation
    tokens = user_tokens(account, conversation.inbox.members)

    broadcast(account, tokens, FIRST_REPLY_CREATED, message.push_event_data, conversation: conversation)
  end

  def conversation_created(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_CREATED)
  end

  def conversation_bot_handoff(event)
    broadcast_to_inbox_members(event, CONVERSATION_BOT_HANDOFF)
  end

  def conversation_read(event)
    broadcast_to_inbox_members(event, CONVERSATION_READ)
  end

  def conversation_status_changed(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_STATUS_CHANGED)
  end

  def conversation_updated(event)
    broadcast_conversation_event(event.data[:conversation], CONVERSATION_UPDATED)
  end

  def conversation_unread_count_changed(event)
    account, inbox_members = ::Conversations::UnreadCounts::BroadcastScope.new(event).perform
    return if account.blank? || !account.feature_enabled?('conversation_unread_counts')

    tokens = user_tokens(account, inbox_members)

    broadcast(account, tokens, CONVERSATION_UNREAD_COUNT_CHANGED, {})
  end

  def conversation_typing_on(event)
    broadcast_typing_event(event, CONVERSATION_TYPING_ON)
  end

  def conversation_typing_off(event)
    broadcast_typing_event(event, CONVERSATION_TYPING_OFF)
  end

  def assignee_changed(event)
    # Model callbacks identify automatic assignment (auto-assignment or automation
    # rules) by performed_by. The V2 AssignmentService also dispatches an event with
    # user (the assigned agent, NOT the performer). Neither requires inferring
    # automation from a missing Current.user.
    notify_previous_assignee(event)
    automatic_assignment = [Inbox, AssignmentPolicy, AutomationRule].include?(event.data[:performed_by].class) || event.data[:user].present?
    broadcast_to_inbox_members(event, ASSIGNEE_CHANGED, automatic_assignment: automatic_assignment)
  end

  def team_changed(event)
    broadcast_to_inbox_members(event, TEAM_CHANGED)
  end

  def conversation_contact_changed(event)
    conversation = event.data.fetch(:conversation)
    labels = Conversations::ContactLabels.for_conversation(conversation.account, conversation)
    broadcast_to_inbox_members(event, CONVERSATION_CONTACT_CHANGED, contact_labels: labels)
  end

  def contact_created(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_CREATED, contact.push_event_data)
  end

  def contact_updated(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_UPDATED, contact.push_event_data)
    broadcast_contact_group_classification_changed(contact) if event.data[:changed_attributes]&.key?('identifier')
  end

  def contact_merged(event)
    contact, account = extract_contact_and_account(event)
    broadcast(account, [account_token(account)], CONTACT_MERGED, contact.push_event_data)
  end

  def contact_deleted(event)
    contact_data = event.data[:contact_data]
    account = Account.find_by(id: contact_data[:account_id])
    return if account.blank?

    broadcast(account, [account_token(account)], CONTACT_DELETED, contact_data)
  end

  def conversation_mentioned(event)
    conversation, account = extract_conversation_and_account(event)
    user = event.data[:user]

    broadcast(account, [user.pubsub_token], CONVERSATION_MENTIONED, conversation.push_event_data, conversation: conversation)
  end

  private

  def account_token(account)
    "account_#{account.id}"
  end

  def broadcast_typing_event(event, event_name)
    conversation = event.data[:conversation]
    user = event.data[:user]
    widget_tokens, client_tokens = split_contact_tokens(typing_contact_inboxes(conversation, user))
    data = {
      conversation: conversation.push_event_data.except(:whatsapp_group),
      user: user.push_event_data,
      is_private: event.data[:is_private] || false
    }

    broadcast(conversation.account, typing_user_tokens(conversation, user) + client_tokens, event_name, data,
              conversation: conversation, contact_tokens: client_tokens,
              widget: { tokens: widget_tokens, data: data.merge(conversation: conversation.widget_push_event_data) })
  end

  # Web widget sessions get the widget payload.
  # Client API sessions get the same full payload as agents and admins.
  def split_contact_tokens(contact_inboxes)
    widget_inboxes, client_inboxes = contact_inboxes.partition { |contact_inbox| contact_inbox.inbox.web_widget? }
    [widget_inboxes.filter_map(&:pubsub_token), client_inboxes.filter_map(&:pubsub_token)]
  end

  def inbox_user_tokens(conversation)
    user_tokens(conversation.account, conversation.inbox.members)
  end

  # Whoever is typing does not get their own typing event
  def typing_user_tokens(conversation, user)
    tokens = inbox_user_tokens(conversation)
    user.respond_to?(:pubsub_token) ? tokens - [user.pubsub_token] : tokens
  end

  def typing_contact_inboxes(conversation, user)
    user.is_a?(Contact) ? [] : [conversation.contact_inbox]
  end

  def user_tokens(account, agents)
    agent_tokens = agents.pluck(:pubsub_token)
    admin_tokens = account.administrators.pluck(:pubsub_token)
    (agent_tokens + admin_tokens).uniq
  end

  def message_contact_inboxes(conversation, message)
    return [] if message.private? || message.activity? || conversation.contact_inbox.nil?

    session_contact_inboxes(conversation.contact_inbox)
  end

  # A verified session also reaches the contact's other verified sessions, in any inbox that still exists
  def session_contact_inboxes(contact_inbox)
    pilot_id = Conversations::AssignmentAccess.inbox_id
    return [contact_inbox] if !contact_inbox.hmac_verified? || contact_inbox.inbox_id == pilot_id

    sessions = contact_inbox.contact.contact_inboxes.where(hmac_verified: true).where.associated(:inbox)
    sessions = sessions.where.not(inbox_id: pilot_id) if pilot_id
    sessions.includes(:inbox).to_a
  end
end

ActionCableListener.prepend_mod_with('ActionCableListener')
