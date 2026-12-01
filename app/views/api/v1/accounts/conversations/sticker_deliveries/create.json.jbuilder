json.payload do
  json.extract! @delivery, :id, :sticker_id, :conversation_id, :message_id, :file_version, :in_reply_to_id, :created_at
  if @delivery.message
    message_data = @delivery.message.agent_view_data(
      @delivery.message.push_event_data,
      conversation: @conversation,
      viewer: Current.user
    )
    json.message message_data.merge(ryze_delivery_pending: Ryze::OutboundDelivery.pending?(@delivery.message))
  else
    json.message nil
  end
end
