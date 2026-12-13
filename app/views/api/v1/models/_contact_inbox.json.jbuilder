can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: resource.inbox&.account || Current.account)
json.source_id can_view_phone ? resource.source_id : Contacts::PiiRedactor.redact_source_id(resource.source_id, channel_type: resource.inbox&.channel_type)
json.inbox do
  json.partial! 'api/v1/models/inbox_slim', formats: [:json], resource: resource.inbox
end
