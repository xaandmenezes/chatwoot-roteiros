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
    attributes = []
    attributes << "Name: #{can_view_phone ? @record.name : Contacts::PiiRedactor.safe_name(@record.name, contact_id: @record.id, phone_number: @record.phone_number)}"
    attributes << "Email: #{@record.email}"
    attributes << "Phone: #{@record.phone_number}" if can_view_phone
    attributes << "Location: #{@record.location}"
    attributes << "Country Code: #{@record.country_code}"
    custom_attrs = can_view_phone ? @record.custom_attributes : Contacts::PiiRedactor.redact_attributes(@record.custom_attributes, phone_number: @record.phone_number)
    @record.account.custom_attribute_definitions.with_attribute_model('contact_attribute').each do |attribute|
      next unless custom_attrs.is_a?(Hash) && custom_attrs.key?(attribute.attribute_key)

      attributes << "#{attribute.attribute_display_name}: #{custom_attrs[attribute.attribute_key]}"
    end
    attributes.join("\n")
  end
end
