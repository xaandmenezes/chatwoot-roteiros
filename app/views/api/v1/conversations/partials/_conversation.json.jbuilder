# TODO: Move this into models jbuilder
# Currently the file there is used only for search endpoint.
# Everywhere else we use conversation builder in partials folder

json.meta do
  if conversation.contact
    json.sender do
      json.partial! 'api/v1/models/contact', formats: [:json], resource: conversation.contact
    end
  else
    json.sender({})
  end
  json.channel conversation.inbox.try(:channel_type)
  if conversation.assigned_entity.is_a?(AgentBot)
    json.assignee do
      json.partial! 'api/v1/models/agent_bot_slim', formats: [:json], resource: conversation.assigned_entity
    end
    json.assignee_type 'AgentBot'
  elsif conversation.assigned_entity.is_a?(User)
    json.assignee do
      json.partial! 'api/v1/models/agent', formats: [:json], resource: conversation.assigned_entity
    end
    json.assignee_type 'User'
  end
  json.partial! 'enterprise/api/v1/conversations/partials/assignee', conversation: conversation if ChatwootApp.enterprise?
  if conversation.team.present?
    json.team do
      json.partial! 'api/v1/models/team', formats: [:json], resource: conversation.team
    end
  end
  json.hmac_verified conversation.contact_inbox&.hmac_verified
end

json.id conversation.display_id
# The dashboard seeds the message thread from this array and then paginates BACKWARD
# by id (before: messages[0].id). Keep the seed as the chronologically latest message,
# but add an id tiebreaker: without it, same-second siblings (e.g. the input_csat survey
# created alongside activity messages during an auto-resolve burst) could resolve to a
# lower-id activity, and backward pagination would then never load the higher-id survey.
last_message = conversation.messages.where(account_id: conversation.account_id)
                           .includes([{ attachments: [{ file_attachment: [:blob] }] }])
                           .reorder(created_at: :desc, id: :desc).first
can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: conversation.account || Current.account)
if last_message.blank?
  json.messages []
else
  data = last_message.push_event_data
  data = last_message.agent_view_data(data, conversation: conversation, viewer: Current.user) if Current.user.is_a?(User)
  data = Contacts::PiiRedactor.redact_message_hash(data) unless can_view_phone
  json.messages [data]
end

json.account_id conversation.account_id
json.uuid conversation.uuid
json.additional_attributes conversation.additional_attributes
json.agent_last_seen_at conversation.agent_last_seen_at.to_i
json.assignee_last_seen_at conversation.assignee_last_seen_at.to_i
json.can_reply conversation.can_reply?
json.ryze_presence_enabled Ryze::Presence.enabled?(conversation) if Current.user.is_a?(User)
json.ryze_history_enabled Ryze::HistoricalSync.enabled?(conversation) if Current.user.is_a?(User)
json.ryze_stickers_enabled Ryze::OutboundDelivery.configured_pilot?(conversation) if Current.user.is_a?(User)
json.whatsapp_group Ryze::GroupConversations.group?(conversation) if Current.user.is_a?(User)
json.anonymous_caller conversation.contact_inbox.anonymous_caller?
json.contact_last_seen_at conversation.contact_last_seen_at.to_i
json.custom_attributes conversation.custom_attributes
json.inbox_id conversation.inbox_id
json.labels conversation.cached_label_list_array
json.contact_labels contact_labels if local_assigns.key?(:contact_labels)
json.muted conversation.muted?
json.snoozed_until conversation.snoozed_until
json.status conversation.status
json.created_at conversation.created_at.to_i
json.updated_at conversation.updated_at.to_f
json.timestamp conversation.last_activity_at.to_i
json.first_reply_created_at conversation.first_reply_created_at.to_i
json.unread_count conversation.unread_incoming_messages.count
last_non_activity = conversation.messages.where(account_id: conversation.account_id).non_activity_messages.first.try(:push_event_data)
last_non_activity = Contacts::PiiRedactor.redact_message_hash(last_non_activity) if last_non_activity.present? && !can_view_phone
json.last_non_activity_message last_non_activity
json.last_activity_at conversation.last_activity_at.to_i
json.priority conversation.priority
json.psr_funnel_stage_id conversation.psr_funnel_stage_id
json.waiting_since conversation.waiting_since.to_i.to_i
json.waiting_initial_reply local_assigns.key?(:waiting_initial_reply) ? waiting_initial_reply : Conversations::WaitingInitialReply.match?(conversation)
json.shared_participant_ids(
  local_assigns.key?(:shared_participant_ids) ? shared_participant_ids : Conversations::SharedAccess.user_ids_for(conversation)
)
sla_applicable = conversation.account.feature_enabled?('sla') && (!conversation.respond_to?(:sla_applicable?) || conversation.sla_applicable?)
json.sla_policy_id sla_applicable ? conversation.sla_policy_id : nil
json.partial! 'enterprise/api/v1/conversations/partials/conversation', conversation: conversation if ChatwootApp.enterprise?
