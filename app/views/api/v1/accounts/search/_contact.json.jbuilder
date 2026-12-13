can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: contact.account || Current.account)
json.email contact.email
json.id contact.id
json.name can_view_phone ? contact.name : Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number)
json.phone_number can_view_phone ? contact.phone_number : nil
json.phone_hidden !can_view_phone && contact.phone_number.present?
json.identifier can_view_phone ? contact.identifier : Contacts::PiiRedactor.redact_identifier(contact.identifier)
json.additional_attributes can_view_phone ? contact.additional_attributes : Contacts::PiiRedactor.redact_attributes(contact.additional_attributes, phone_number: contact.phone_number)
json.last_activity_at contact.last_activity_at&.to_i
