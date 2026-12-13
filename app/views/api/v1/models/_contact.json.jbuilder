can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: resource.account || Current.account)
json.additional_attributes can_view_phone ? resource.additional_attributes : Contacts::PiiRedactor.redact_attributes(resource.additional_attributes, phone_number: resource.phone_number)
json.availability_status resource.availability_status
json.email resource.email
json.id resource.id
json.name can_view_phone ? resource.name : Contacts::PiiRedactor.safe_name(resource.name, contact_id: resource.id, phone_number: resource.phone_number)
json.phone_number can_view_phone ? resource.phone_number : nil
json.phone_hidden !can_view_phone && resource.phone_number.present?
json.blocked resource.blocked
json.identifier can_view_phone ? resource.identifier : Contacts::PiiRedactor.redact_identifier(resource.identifier)
json.company_id resource.company_id if Current.account&.feature_enabled?('companies')
json.thumbnail resource.avatar_url
json.custom_attributes can_view_phone ? resource.custom_attributes : Contacts::PiiRedactor.redact_attributes(resource.custom_attributes, phone_number: resource.phone_number)
json.last_activity_at resource.last_activity_at.to_i if resource[:last_activity_at].present?
json.created_at resource.created_at.to_i if resource[:created_at].present?
# we only want to output contact inbox when its /contacts endpoints
if defined?(with_contact_inboxes) && with_contact_inboxes.present?
  json.contact_inboxes do
    json.array! resource.contact_inboxes do |contact_inbox|
      json.partial! 'api/v1/models/contact_inbox', formats: [:json], resource: contact_inbox
    end
  end
end
