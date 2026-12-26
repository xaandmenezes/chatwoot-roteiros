contact_labels_by_id = Conversations::ContactLabels.for_conversations(Current.account, @conversations)
waiting_initial_reply_ids = Conversations::WaitingInitialReply.ids_for(@conversations)
shared_participant_ids_by_conv = Conversations::SharedAccess.user_ids_by_conversation(@conversations)

json.data do
  json.meta do
    json.mine_count @conversations_count[:mine_count]
    json.waiting_count @conversations_count[:waiting_count]
    json.assigned_count @conversations_count[:assigned_count]
    json.unassigned_count @conversations_count[:unassigned_count]
    json.all_count @conversations_count[:all_count]
  end
  json.payload do
    json.array! @conversations do |conversation|
      json.partial! 'api/v1/conversations/partials/conversation',
                    formats: [:json],
                    conversation: conversation,
                    contact_labels: contact_labels_by_id.fetch(conversation.contact_id, []),
                    waiting_initial_reply: waiting_initial_reply_ids.include?(conversation.id),
                    shared_participant_ids: shared_participant_ids_by_conv.fetch(conversation.id, [])
    end
  end
end
