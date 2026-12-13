module Contacts::PiiViariRedactor
  PHONE_KEYS = %w[telefone clienteTelefone cliente_telefone phone phone_number celular whatsapp].freeze
  PARTNER_CONTAINER_KEYS = %w[parceiro parceiros fornecedor fornecedores].freeze

  module_function

  def redact_payload(payload, contact_phone: nil, in_partner_context: false)
    return payload.map { |item| redact_payload(item, contact_phone: contact_phone, in_partner_context: in_partner_context) } if payload.is_a?(Array)
    return payload unless payload.is_a?(Hash)

    payload.each_with_object({}) do |(k, v), acc|
      acc[k] = redact_entry(k.to_s, v, contact_phone: contact_phone, in_partner_context: in_partner_context)
    end
  end

  def scrub_phone_from_text(text, contact_phone)
    return text if text.blank? || contact_phone.blank?

    digits = contact_phone.to_s.gsub(/\D/, '')
    return text if digits.length < 8

    tail = digits.last(8)
    pattern = /(?:\+?\d{1,3}[\s\-\.]?)?(?:\(?\d{2,3}\)?[\s\-\.]?)?(?:9[\s\-\.]?)?#{Regexp.escape(tail[0, 4])}[\s\-\.]?#{Regexp.escape(tail[4, 4])}/
    text.gsub(pattern, '[telefone protegido]')
  end

  def redact_entry(key_str, value, contact_phone:, in_partner_context:)
    return nil if !in_partner_context && PHONE_KEYS.include?(key_str)
    return scrub_phone_from_text(value, contact_phone) if key_str == 'textoWhatsapp' && value.is_a?(String)

    child_partner = in_partner_context || PARTNER_CONTAINER_KEYS.include?(key_str)
    redact_payload(value, contact_phone: contact_phone, in_partner_context: child_partner)
  end
  private_class_method :redact_entry
end
