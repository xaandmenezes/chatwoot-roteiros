json.payload do
  json.extract! @delivery, :id, :catalog_id, :conversation_id, :message_id, :file_version, :created_at
  json.message @delivery.message&.push_event_data
end
