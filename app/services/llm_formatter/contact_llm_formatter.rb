class LlmFormatter::ContactLlmFormatter < LlmFormatter::DefaultLlmFormatter
  def format(*)
    sections = []
    sections << "Contact ID: ##{@record.id}"
    sections << 'Contact Attributes:'
    sections << build_attributes
    sections << 'Contact Notes:'
    sections << if @record.notes.any?
                  build_notes
                else
                  'No notes for this contact'
                end

    sections.join("\n")
  end

  private

  def build_notes
    @record.notes.all.map { |note| " - #{note.content}" }.join("\n")
  end

  def build_attributes
    can_view_phone = Contacts::PiiVisibility.current_user_can_view_phone?(account: @record.account)
    attributes = [
      "Name: #{contact_display_name(can_view_phone)}",
      "Email: #{@record.email}",
      ("Phone: #{@record.phone_number}" if can_view_phone),
      "Location: #{@record.location}",
      "Country Code: #{@record.country_code}"
    ].compact
    append_custom_attributes(attributes, can_view_phone)
    attributes.join("\n")
  end

  def contact_display_name(can_view_phone)
    return @record.name if can_view_phone

    Contacts::PiiRedactor.safe_name(@record.name, contact_id: @record.id, phone_number: @record.phone_number)
  end

  def append_custom_attributes(attributes, can_view_phone)
    custom_attrs = visible_custom_attributes(can_view_phone)
    @record.account.custom_attribute_definitions.with_attribute_model('contact_attribute').each do |attribute|
      next unless custom_attrs.key?(attribute.attribute_key)

      attributes << "#{attribute.attribute_display_name}: #{custom_attrs[attribute.attribute_key]}"
    end
  end

  def visible_custom_attributes(can_view_phone)
    attrs = @record.custom_attributes
    return {} unless attrs.is_a?(Hash)

    can_view_phone ? attrs : Contacts::PiiRedactor.redact_attributes(attrs, phone_number: @record.phone_number)
  end
end
