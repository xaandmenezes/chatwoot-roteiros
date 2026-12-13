can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?
json.payload do
  json.array! @contactable_inboxes do |contactable_inbox|
    json.inbox do
      json.partial! 'api/v1/models/inbox_slim', formats: [:json], resource: contactable_inbox[:inbox]
    end
    json.source_id(
      can_view_phone ? contactable_inbox[:source_id] : Contacts::PiiRedactor.redact_source_id(contactable_inbox[:source_id], channel_type: contactable_inbox[:inbox]&.channel_type)
    )
  end
end
