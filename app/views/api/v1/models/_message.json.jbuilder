json.id message.id
json.content message.content
json.inbox_id message.inbox_id
json.echo_id message.echo_id if message.echo_id
json.conversation_id message.conversation.display_id
json.message_type message.message_type_before_type_cast
json.merge! message.historical_event_data if message.historical_import?
json.content_type message.content_type
json.status message.status
json.content_attributes message.content_attributes
public_metadata = message.additional_attributes&.slice('ryze_edited_at', 'scheduled_message_id')
json.additional_attributes public_metadata if public_metadata.present?
json.created_at message.created_at.to_i
json.private message.private
json.source_id message.source_id
can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: message.account || Current.account)
if message.sender
  sender_data = message.sender.push_event_data
  sender_data = Contacts::PiiRedactor.redact_contact_hash(sender_data) if !can_view_phone && message.sender.is_a?(Contact)
  json.sender sender_data
end
if message.attachments.present?
  attachments_data = message.attachments_event_data
  attachments_data = attachments_data.map { |att| Contacts::PiiRedactor.redact_attachment_hash(att) } unless can_view_phone
  json.attachments attachments_data
end

json.set! :call, message.call.push_event_data if message.content_type == 'voice_call' && message.respond_to?(:call) && message.call.present?
