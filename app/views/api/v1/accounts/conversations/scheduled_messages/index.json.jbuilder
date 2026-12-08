json.meta do
  json.timezone @timezone
  json.capabilities @capabilities
end

json.payload do
  json.array! @scheduled_messages do |scheduled_message|
    json.partial! 'api/v1/accounts/conversations/scheduled_messages/scheduled_message', scheduled_message: scheduled_message
  end
end
