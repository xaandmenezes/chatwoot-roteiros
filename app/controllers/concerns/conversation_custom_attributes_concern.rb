module ConversationCustomAttributesConcern
  def custom_attributes
    permitted = params.permit(custom_attributes: {})[:custom_attributes]
    raw_attrs = permitted&.to_h
    error = validate_and_normalize_lead_temperature!(raw_attrs)
    return render_could_not_create_error(error) if error.present?

    @conversation.with_lock do
      # When `merge` is truthy, only the keys sent are updated and the rest are kept, matching the contacts endpoint.
      # Replace stays the default so existing integrations are unaffected.
      current_attrs = @conversation.custom_attributes || {}
      resolved = ActiveModel::Type::Boolean.new.cast(params[:merge]) ? current_attrs.merge(raw_attrs || {}) : raw_attrs
      clear_blank_lead_temperature!(resolved, raw_attrs)
      @conversation.custom_attributes = resolved
      @conversation.save!
    end
  end

  def destroy_custom_attributes
    @conversation.with_lock do
      @conversation.custom_attributes = (@conversation.custom_attributes || {}).excluding(params[:custom_attributes])
      @conversation.save!
    end
  end

  private

  def validate_and_normalize_lead_temperature!(raw_attrs)
    key = Psr::CommercialSetupService::TEMPERATURE_ATTRIBUTE_KEY
    return nil unless raw_attrs.is_a?(Hash) && raw_attrs.key?(key)

    normalized = raw_attrs[key].to_s.strip.downcase
    if normalized.blank?
      raw_attrs[key] = nil
      return nil
    end

    allowed_values = allowed_lead_temperature_values
    return "Invalid #{key} value. Allowed values: #{allowed_values.join(', ')}" if allowed_values.exclude?(normalized)

    raw_attrs[key] = normalized
    nil
  end

  def clear_blank_lead_temperature!(resolved, raw_attrs)
    key = Psr::CommercialSetupService::TEMPERATURE_ATTRIBUTE_KEY
    return unless resolved.is_a?(Hash) && raw_attrs.is_a?(Hash) && raw_attrs.key?(key) && raw_attrs[key].nil?

    resolved.delete(key)
  end

  def allowed_lead_temperature_values
    definition = @conversation.account.custom_attribute_definitions.find_by(
      attribute_model: :conversation_attribute,
      attribute_key: Psr::CommercialSetupService::TEMPERATURE_ATTRIBUTE_KEY
    )
    values = Array(definition&.attribute_values).map { |val| val.to_s.strip.downcase }.compact_blank
    values.presence || Psr::CommercialSetupService::TEMPERATURE_VALUES
  end
end
