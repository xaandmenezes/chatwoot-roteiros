module Contacts::PiiPayloadRedactor
  module_function

  def redact_contact_hash(data)
    return data unless data.is_a?(Hash)

    result = data.deep_dup
    sym = symbol_hash?(result, :id, :phone_number, :name)
    orig_phone = fetch_key(result, :phone_number)
    apply_contact_scalar_redactions!(result, orig_phone, sym: sym)
    apply_contact_nested_redactions!(result, orig_phone, sym: sym)
    result
  end

  def redact_contact_inbox_hash(contact_inbox, channel_type: nil)
    return nil if contact_inbox.blank?

    hash = contact_inbox.is_a?(Hash) ? contact_inbox.deep_dup : contact_inbox.as_json
    return hash unless hash.is_a?(Hash) && key?(hash, :source_id)

    resolved_channel = channel_type || hash.dig(:inbox, :channel_type) || hash.dig('inbox', 'channel_type')
    redacted = Contacts::PiiRedactor.redact_source_id(fetch_key(hash, :source_id), channel_type: resolved_channel)
    write_key(hash, :source_id, redacted, sym: hash.key?(:source_id))
    hash
  end

  def redact_attachment_hash(attachment)
    return attachment unless attachment.is_a?(Hash) && fetch_key(attachment, :file_type).to_s == 'contact'

    result = attachment.deep_dup
    sym = result.key?(:file_type)
    if key?(result, :fallback_title) && Contacts::PiiRedactor.phone_like_string?(fetch_key(result, :fallback_title))
      write_key(result, :fallback_title, nil, sym: sym)
    end
    meta = fetch_key(result, :meta)
    write_key(result, :meta, Contacts::PiiRedactor.redact_attributes(meta), sym: sym) if meta.is_a?(Hash)
    result
  end

  def symbol_hash?(hash, *keys)
    keys.any? { |k| hash.key?(k) }
  end

  def fetch_key(hash, key)
    hash.key?(key) ? hash[key] : hash[key.to_s]
  end

  def key?(hash, key)
    hash.key?(key) || hash.key?(key.to_s)
  end

  def write_key(hash, key, value, sym:)
    target_key = if hash.key?(key)
                   key
                 elsif hash.key?(key.to_s)
                   key.to_s
                 else
                   sym ? key : key.to_s
                 end
    hash[target_key] = value
  end

  def apply_contact_scalar_redactions!(result, orig_phone, sym:)
    write_key(result, :phone_number, nil, sym: sym)
    write_key(result, :phone_hidden, orig_phone.present?, sym: sym)
    if key?(result, :identifier)
      write_key(result, :identifier, Contacts::PiiRedactor.redact_identifier(fetch_key(result, :identifier)), sym: sym)
    end
    return unless key?(result, :name)

    safe = Contacts::PiiRedactor.safe_name(fetch_key(result, :name), contact_id: fetch_key(result, :id), phone_number: orig_phone)
    write_key(result, :name, safe, sym: sym)
  end
  private_class_method :apply_contact_scalar_redactions!

  def apply_contact_nested_redactions!(result, orig_phone, sym:)
    %i[additional_attributes custom_attributes].each do |attr|
      next unless key?(result, attr)

      write_key(result, attr, Contacts::PiiRedactor.redact_attributes(fetch_key(result, attr), phone_number: orig_phone), sym: sym)
    end
    inboxes = fetch_key(result, :contact_inboxes)
    write_key(result, :contact_inboxes, inboxes.map { |ci| redact_contact_inbox_hash(ci) }, sym: sym) if inboxes.is_a?(Array)
  end
  private_class_method :apply_contact_nested_redactions!
end
