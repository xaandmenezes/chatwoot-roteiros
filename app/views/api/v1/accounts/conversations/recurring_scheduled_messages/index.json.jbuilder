json.meta do
  json.timezone @timezone
  json.capabilities @capabilities
end

json.payload do
  json.array! @recurring_scheduled_messages do |recurring_scheduled_message|
    json.partial! 'api/v1/accounts/conversations/recurring_scheduled_messages/recurring_scheduled_message',
                  recurring_scheduled_message: recurring_scheduled_message
  end
end
