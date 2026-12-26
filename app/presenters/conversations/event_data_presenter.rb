class Conversations::EventDataPresenter < SimpleDelegator
  def push_data
    {
      additional_attributes: additional_attributes,
      **push_channel_state,
      contact_inbox: push_contact_inbox,
      id: display_id,
      messages: push_messages,
      labels: label_list,
      meta: push_meta,
      status: status,
      custom_attributes: custom_attributes,
      snoozed_until: snoozed_until,
      unread_count: unread_incoming_messages.count,
      first_reply_created_at: first_reply_created_at,
      priority: priority,
      waiting_since: waiting_since.to_i,
      **push_psr_state,
      **push_timestamps
    }
  end

  # Like #push_data but with message text normalized for external integrations (webhooks).
  def webhook_data
    push_data.except(:whatsapp_group, :waiting_initial_reply, :shared_participant_ids).merge(
      account: account.webhook_data,
      messages: webhook_push_messages
    )
  end

  # The widget learns the conversation's id, inbox, read state and status, not the contact or the agents
  def widget_data
    {
      id: display_id,
      inbox_id: inbox_id,
      contact_last_seen_at: contact_last_seen_at.to_i,
      status: status
    }
  end

  private

  def push_contact_inbox
    return contact_inbox unless inbox_id == Conversations::AssignmentAccess.inbox_id

    contact_inbox&.as_json(except: :pubsub_token)
  end

  def push_messages
    [messages.where(account_id: account_id).chat.last&.push_event_data].compact
  end

  def webhook_push_messages
    [messages.where(account_id: account_id).chat.last&.webhook_push_event_data].compact
  end

  def push_channel_state
    data = {
      anonymous_caller: contact_inbox&.anonymous_caller?,
      can_reply: can_reply?,
      channel: inbox.try(:channel_type),
      inbox_id: inbox_id
    }
    data[:whatsapp_group] = Ryze::GroupConversations.group?(__getobj__) if Ryze::GroupConversations.enabled_inbox?(inbox)
    data
  end

  def push_meta
    {
      sender: contact.push_event_data,
      assignee: assigned_entity&.push_event_data,
      assignee_type: assignee_type,
      team: team&.push_event_data,
      hmac_verified: contact_inbox&.hmac_verified
    }
  end

  def push_psr_state
    {
      psr_funnel_stage_id: psr_funnel_stage_id,
      waiting_initial_reply: Conversations::WaitingInitialReply.match?(__getobj__),
      shared_participant_ids: Conversations::SharedAccess.user_ids_for(__getobj__)
    }
  end

  def push_timestamps
    {
      agent_last_seen_at: agent_last_seen_at.to_i,
      contact_last_seen_at: contact_last_seen_at.to_i,
      last_activity_at: last_activity_at.to_i,
      timestamp: last_activity_at.to_i,
      created_at: created_at.to_i,
      updated_at: updated_at.to_f
    }
  end
end
Conversations::EventDataPresenter.prepend_mod_with('Conversations::EventDataPresenter')
