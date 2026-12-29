module Contacts::PiiRedactor
  GROUP_JID_SUFFIX = '@g.us'.freeze
  JID_REGEX = /@(?:s\.whatsapp\.net|c\.us|lid)\z/i
  PHONE_CHAR_REGEX = /\A[\+\d\(\)\s\-\.]+\z/
  SENSITIVE_ATTR_KEY_REGEX = /\b(?:phone|phone_number|telefone|celular|whatsapp_number|wa_id|jid|msisdn|mobile|social_whatsapp_user_name)\b/i
  PHONE_CHANNELS = %w[Channel::Whatsapp Channel::TwilioSms Channel::Sms Channel::Voice Channel::Api].freeze

  module_function

  def phone_like_string?(value, reference_phone: nil)
    text = value.to_s.strip
    return false if text.blank? || text.end_with?(GROUP_JID_SUFFIX)
    return true if text.match?(JID_REGEX)

    digits = text.gsub(/\D/, '')
    return false if digits.length < 8

    matches_reference_phone?(digits, reference_phone) || text.match?(PHONE_CHAR_REGEX)
  end

  def safe_name(name, contact_id: nil, phone_number: nil)
    text = name.to_s.strip
    return name if text.blank? || !phone_like_string?(text, reference_phone: phone_number)

    contact_id.present? ? "Contato ##{contact_id}" : 'Contato'
  end

  def safe_name_search_sql(param_name: 'search', table: 'contacts')
    "(#{table}.name ILIKE :#{param_name} AND (#{table}.phone_number IS NULL OR #{table}.phone_number = '' OR " \
      "regexp_replace(COALESCE(#{table}.name, ''), '\\D', '', 'g') != regexp_replace(#{table}.phone_number, '\\D', '', 'g')))"
  end

  def contact_search_sql(can_view_phone:, identifier_op: 'ILIKE', param_name: 'search', digits_param: nil)
    return "#{safe_name_search_sql(param_name: param_name)} OR email ILIKE :#{param_name}" unless can_view_phone

    base = "name ILIKE :#{param_name} OR email ILIKE :#{param_name} OR phone_number ILIKE :#{param_name} " \
           "OR contacts.identifier #{identifier_op} :#{param_name}"
    digits_param.present? ? "#{base} OR #{phone_digits_sql('phone_number', digits_param)}" : base
  end

  def conversation_search_sql(can_view_phone:, digits_param: nil)
    contact_clause = if can_view_phone
                       base = 'contacts.name ILIKE :search OR contacts.phone_number ILIKE :search OR contacts.identifier ILIKE :search'
                       digits_param.present? ? "#{base} OR #{phone_digits_sql('contacts.phone_number', digits_param)}" : base
                     else
                       safe_name_search_sql
                     end
    "cast(conversations.display_id as text) ILIKE :search OR #{contact_clause} " \
      "OR contacts.email ILIKE :search OR conversations.additional_attributes->>'mail_subject' ILIKE :search"
  end

  def phone_digits_sql(column, digits_param) = "regexp_replace(COALESCE(#{column}, ''), '\\D', '', 'g') ILIKE :#{digits_param}"

  def search_bindings(query, can_view_phone:)
    digits = query.to_s.gsub(/\D/, '')
    return [{ search: "%#{query}%" }, nil] unless can_view_phone && digits.length >= 3

    [{ search: "%#{query}%", digits_search: "%#{digits}%" }, 'digits_search']
  end

  def redact_identifier(identifier)
    return nil if identifier.blank?
    return identifier if identifier.to_s.end_with?(GROUP_JID_SUFFIX)

    nil
  end

  def redact_source_id(source_id, channel_type: nil)
    return nil if source_id.blank?
    return source_id if source_id.to_s.end_with?(GROUP_JID_SUFFIX)
    return nil if PHONE_CHANNELS.include?(channel_type.to_s) || phone_like_string?(source_id)

    source_id
  end

  def redact_attributes(attrs, phone_number: nil)
    return attrs unless attrs.is_a?(Hash)

    attrs.each_with_object({}) do |(key, val), acc|
      next if skip_attribute_entry?(key.to_s, val, phone_number)

      acc[key] = redact_attribute_value(key.to_s, val, phone_number)
    end
  end

  def redact_contact_hash(data)
    Contacts::PiiPayloadRedactor.redact_contact_hash(data)
  end

  def redact_message_hash(data)
    Contacts::PiiEventRedactor.redact_message_hash(data)
  end

  def redact_attachment_hash(att)
    Contacts::PiiPayloadRedactor.redact_attachment_hash(att)
  end

  def redact_event_payload(event_name, data)
    Contacts::PiiEventRedactor.redact_event_payload(event_name, data)
  end

  def redact_viari_payload(payload, contact_phone: nil)
    Contacts::PiiViariRedactor.redact_payload(payload, contact_phone: contact_phone)
  end

  def matches_reference_phone?(digits, reference_phone)
    ref_digits = reference_phone.to_s.gsub(/\D/, '')
    return false if ref_digits.length < 8

    digits == ref_digits || digits.end_with?(ref_digits.last(8)) || ref_digits.end_with?(digits.last(8))
  end
  private_class_method :matches_reference_phone?

  def skip_attribute_entry?(key_str, val, phone_number)
    return true if key_str.match?(SENSITIVE_ATTR_KEY_REGEX)

    val.is_a?(String) && phone_number.present? && phone_like_string?(val, reference_phone: phone_number)
  end
  private_class_method :skip_attribute_entry?

  def redact_attribute_value(key_str, val, phone_number)
    return redact_social_profiles(val, phone_number) if key_str == 'social_profiles' && val.is_a?(Hash)
    return redact_attributes(val, phone_number: phone_number) if val.is_a?(Hash)

    val
  end
  private_class_method :redact_attribute_value

  def redact_social_profiles(profiles, phone_number)
    profiles.reject { |k, v| k.to_s == 'whatsapp' && (v.blank? || phone_like_string?(v, reference_phone: phone_number)) }
  end
  private_class_method :redact_social_profiles
end
