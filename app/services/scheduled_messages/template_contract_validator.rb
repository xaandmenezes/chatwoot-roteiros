class ScheduledMessages::TemplateContractValidator
  PLACEHOLDER_PATTERN = /\{\{\s*([^}]+?)\s*\}\}/
  MEDIA_HEADER_FORMATS = %w[IMAGE VIDEO DOCUMENT].freeze

  def self.validate(record)
    new(record).validate
  end

  def initialize(record)
    @record = record
    @template_params = normalize_hash(record.template_params)
  end

  def validate
    return if @template_params.blank?
    return add_error(:template_params, 'template_params_invalid', 'Template parameters must be a valid object') unless @template_params.is_a?(Hash)
    return unless validate_capability!
    return unless validate_identity!

    template = find_approved_template
    return add_error(:template_params, 'template_not_found', 'Approved WhatsApp template not found') if template.blank?

    validate_required_parameters(template)
  end

  private

  def normalize_hash(value)
    value.is_a?(Hash) ? value.deep_stringify_keys : value
  end

  def capabilities
    @capabilities ||= if @record.conversation.present?
                        ScheduledMessages::TransportCapabilities.for_conversation(@record.conversation)
                      else
                        ScheduledMessages::TransportCapabilities.for_inbox(@record.inbox)
                      end
  end

  def validate_capability!
    return true if capabilities[:approved_templates]

    add_error(:template_params, 'templates_unsupported', 'Approved templates are not supported on this channel')
    false
  end

  def validate_identity!
    return true if @template_params['name'].present? && @template_params['language'].present?

    add_error(:template_params, 'template_identity_required', 'Template name and language are required')
    false
  end

  def find_approved_template
    ScheduledMessages::TransportCapabilities.approved_templates_list(@record.inbox).find do |template|
      template['name'] == @template_params['name'] &&
        template['language'].to_s.casecmp?(@template_params['language'].to_s)
    end
  end

  def validate_required_parameters(template)
    enhanced = normalize_processed_params(template)
    return unless enhanced

    components = Array(template['components'])
    validate_body_parameters(components, enhanced['body'])
    validate_header_parameters(components, enhanced['header'])
  end

  def normalize_processed_params(template)
    converter = Whatsapp::TemplateParameterConverterService.new(@template_params.deep_dup, template)
    converter.normalize_to_enhanced['processed_params'] || {}
  rescue ArgumentError
    add_error(:template_params, 'template_params_invalid', 'Template processed_params format is invalid')
    nil
  end

  def validate_body_parameters(components, body_params)
    body_component = components.find { |component| component['type'] == 'BODY' }
    return if body_component.blank?

    placeholders = extract_placeholders(body_component['text'])
    validate_text_placeholders(placeholders, body_params, 'BODY')
  end

  def validate_header_parameters(components, header_params)
    header_component = components.find { |component| component['type'] == 'HEADER' }
    return if header_component.blank?

    format = header_component['format'].to_s.upcase
    if format == 'TEXT'
      placeholders = extract_placeholders(header_component['text'])
      validate_text_placeholders(placeholders, header_params, 'HEADER')
    elsif MEDIA_HEADER_FORMATS.include?(format)
      validate_media_header(header_params, format)
    end
  end

  def extract_placeholders(text)
    text.to_s.scan(PLACEHOLDER_PATTERN).flatten.uniq
  end

  def validate_text_placeholders(placeholders, component_params, component_name)
    return if placeholders.empty?

    unless component_params.is_a?(Hash)
      return add_error(:template_params, 'template_params_missing', "Missing required #{component_name} template parameters")
    end

    missing = placeholders.reject { |key| present_param_value?(component_params[key]) }
    return if missing.empty?

    add_error(:template_params, 'template_params_missing', "Missing required #{component_name} template parameters: #{missing.join(', ')}")
  end

  def validate_media_header(header_params, format)
    unless header_params.is_a?(Hash) && header_params['media_url'].present? && header_params['media_type'].present?
      return add_error(:template_params, 'template_header_media_required', "Header media_url and media_type are required for #{format}")
    end

    return if header_params['media_type'].to_s.casecmp?(format)

    add_error(:template_params, 'template_header_media_mismatch', "Header media_type must match #{format.downcase}")
  end

  def present_param_value?(value)
    value.is_a?(Hash) ? value.present? : value.to_s.strip.present?
  end

  def add_error(attribute, key, default_message)
    @record.errors.add(attribute, I18n.t("errors.scheduled_messages.#{key}", default: default_message))
  end
end
