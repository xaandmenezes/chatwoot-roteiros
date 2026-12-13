module Contacts
  module PiiRedactor
    GROUP_JID_SUFFIX = '@g.us'.freeze
    JID_REGEX = /@(?:s\.whatsapp\.net|c\.us|lid)\z/i
    PHONE_CHAR_REGEX = /\A[\+\d\(\)\s\-\.]+\z/
    SENSITIVE_ATTR_KEY_REGEX = /\b(?:phone|phone_number|telefone|celular|whatsapp_number|wa_id|jid|msisdn|mobile|social_whatsapp_user_name)\b/i
    PHONE_CHANNELS = %w[
      Channel::Whatsapp
      Channel::TwilioSms
      Channel::Sms
      Channel::Voice
      Channel::Api
    ].freeze
    VIARI_PHONE_KEYS = %w[
      telefone
      clienteTelefone
      cliente_telefone
      phone
      phone_number
      celular
      whatsapp
    ].freeze
    VIARI_PARTNER_CONTAINER_KEYS = %w[parceiro parceiros fornecedor fornecedores].freeze
    CONTACT_EVENTS = %w[
      contact.created
      contact.updated
      contact.merged
      contact.deleted
    ].freeze
    CONVERSATION_EVENTS = %w[
      conversation.created
      conversation.updated
      conversation.status_changed
      conversation.read
      conversation.contact_changed
      assignee.changed
      team.changed
    ].freeze
    MESSAGE_EVENTS = %w[
      message.created
      message.updated
    ].freeze

    module_function

    def phone_like_string?(value, reference_phone: nil)
      text = value.to_s.strip
      return false if text.blank?
      return false if text.end_with?(GROUP_JID_SUFFIX)
      return true if text.match?(JID_REGEX)

      digits = text.gsub(/\D/, '')
      return false if digits.length < 8

      if reference_phone.present?
        ref_digits = reference_phone.to_s.gsub(/\D/, '')
        return true if ref_digits.length >= 8 && (digits == ref_digits || digits.end_with?(ref_digits.last(8)) || ref_digits.end_with?(digits.last(8)))
      end

      text.match?(PHONE_CHAR_REGEX)
    end

    def safe_name(name, contact_id: nil, phone_number: nil)
      text = name.to_s.strip
      return name if text.blank?
      return name unless phone_like_string?(text, reference_phone: phone_number)

      contact_id.present? ? "Contato ##{contact_id}" : 'Contato'
    end

    def redact_identifier(identifier)
      return nil if identifier.blank?
      return identifier if identifier.to_s.end_with?(GROUP_JID_SUFFIX)

      nil
    end

    def redact_source_id(source_id, channel_type: nil)
      return nil if source_id.blank?
      return source_id if source_id.to_s.end_with?(GROUP_JID_SUFFIX)
      return nil if PHONE_CHANNELS.include?(channel_type.to_s)
      return nil if phone_like_string?(source_id)

      source_id
    end

    def redact_attributes(attrs, phone_number: nil)
      return attrs unless attrs.is_a?(Hash)

      attrs.each_with_object({}) do |(key, val), acc|
        key_str = key.to_s
        next if key_str.match?(SENSITIVE_ATTR_KEY_REGEX)

        if key_str == 'social_profiles' && val.is_a?(Hash)
          acc[key] = redact_social_profiles(val, phone_number: phone_number)
        elsif val.is_a?(Hash)
          acc[key] = redact_attributes(val, phone_number: phone_number)
        elsif val.is_a?(String) && phone_number.present? && phone_like_string?(val, reference_phone: phone_number)
          next
        else
          acc[key] = val
        end
      end
    end

    def redact_social_profiles(profiles, phone_number: nil)
      profiles.each_with_object({}) do |(k, v), acc|
        next if k.to_s == 'whatsapp' && (v.blank? || phone_like_string?(v, reference_phone: phone_number))

        acc[k] = v
      end
    end

    def redact_contact_hash(data)
      return data unless data.is_a?(Hash)

      result = data.deep_dup
      sym = result.key?(:id) || result.key?(:phone_number) || result.key?(:name)
      orig_phone = fetch_key(result, :phone_number)
      contact_id = fetch_key(result, :id)
      orig_name = fetch_key(result, :name)

      write_key(result, :phone_number, nil, sym: sym)
      write_key(result, :phone_hidden, orig_phone.present?, sym: sym)
      write_key(result, :identifier, redact_identifier(fetch_key(result, :identifier)), sym: sym) if has_key?(result, :identifier)
      write_key(result, :name, safe_name(orig_name, contact_id: contact_id, phone_number: orig_phone), sym: sym) if has_key?(result, :name)

      if has_key?(result, :additional_attributes)
        write_key(result, :additional_attributes, redact_attributes(fetch_key(result, :additional_attributes), phone_number: orig_phone), sym: sym)
      end
      if has_key?(result, :custom_attributes)
        write_key(result, :custom_attributes, redact_attributes(fetch_key(result, :custom_attributes), phone_number: orig_phone), sym: sym)
      end

      if has_key?(result, :contact_inboxes) && fetch_key(result, :contact_inboxes).is_a?(Array)
        write_key(result, :contact_inboxes, fetch_key(result, :contact_inboxes).map { |ci| redact_contact_inbox_hash(ci) }, sym: sym)
      end

      result
    end

    def redact_contact_inbox_hash(contact_inbox, channel_type: nil)
      return nil if contact_inbox.blank?

      hash = contact_inbox.is_a?(Hash) ? contact_inbox.deep_dup : contact_inbox.as_json
      return hash unless hash.is_a?(Hash)

      sym = hash.key?(:source_id)
      resolved_channel = channel_type || hash.dig(:inbox, :channel_type) || hash.dig('inbox', 'channel_type')
      write_key(hash, :source_id, redact_source_id(fetch_key(hash, :source_id), channel_type: resolved_channel), sym: sym) if has_key?(hash, :source_id)
      hash
    end

    def redact_message_hash(data)
      return data unless data.is_a?(Hash)

      result = data.deep_dup
      sym = result.key?(:id) || result.key?(:sender) || result.key?(:conversation)

      sender = fetch_key(result, :sender)
      sender_type = fetch_key(result, :sender_type)
      if sender.is_a?(Hash) && (fetch_key(sender, :type).to_s == 'contact' || sender_type.to_s == 'Contact')
        write_key(result, :sender, redact_contact_hash(sender), sym: sym)
      end

      conv = fetch_key(result, :conversation)
      if conv.is_a?(Hash) && has_key?(conv, :contact_inbox)
        conv_sym = conv.key?(:contact_inbox)
        write_key(conv, :contact_inbox, redact_contact_inbox_hash(fetch_key(conv, :contact_inbox)), sym: conv_sym)
      end

      attachments = fetch_key(result, :attachments)
      if attachments.is_a?(Array)
        write_key(result, :attachments, attachments.map { |att| redact_attachment_hash(att) }, sym: sym)
      end

      result
    end

    def redact_attachment_hash(attachment)
      return attachment unless attachment.is_a?(Hash)

      file_type = fetch_key(attachment, :file_type).to_s
      return attachment unless file_type == 'contact'

      result = attachment.deep_dup
      sym = result.key?(:file_type)
      write_key(result, :fallback_title, nil, sym: sym) if has_key?(result, :fallback_title) && phone_like_string?(fetch_key(result, :fallback_title))
      meta = fetch_key(result, :meta)
      write_key(result, :meta, redact_attributes(meta), sym: sym) if meta.is_a?(Hash)
      result
    end

    def redact_conversation_hash(data)
      return data unless data.is_a?(Hash)

      result = data.deep_dup
      sym = result.key?(:id) || result.key?(:meta) || result.key?(:contact_inbox)
      channel_type = fetch_key(result, :channel) || result.dig(:meta, :channel) || result.dig('meta', 'channel')

      meta = fetch_key(result, :meta)
      if meta.is_a?(Hash) && has_key?(meta, :sender)
        meta_sym = meta.key?(:sender)
        write_key(meta, :sender, redact_contact_hash(fetch_key(meta, :sender)), sym: meta_sym)
      end

      if has_key?(result, :contact_inbox)
        write_key(result, :contact_inbox, redact_contact_inbox_hash(fetch_key(result, :contact_inbox), channel_type: channel_type), sym: sym)
      end

      messages = fetch_key(result, :messages)
      if messages.is_a?(Array)
        write_key(result, :messages, messages.map { |m| redact_message_hash(m) }, sym: sym)
      end

      if has_key?(result, :last_non_activity_message) && fetch_key(result, :last_non_activity_message).is_a?(Hash)
        write_key(result, :last_non_activity_message, redact_message_hash(fetch_key(result, :last_non_activity_message)), sym: sym)
      end

      result
    end

    def redact_event_payload(event_name, data)
      return data unless data.is_a?(Hash)

      name = event_name.to_s
      return redact_contact_hash(data) if CONTACT_EVENTS.include?(name)
      return redact_conversation_hash(data) if CONVERSATION_EVENTS.include?(name)
      return redact_message_hash(data) if MESSAGE_EVENTS.include?(name)

      data
    end

    def redact_viari_payload(payload, contact_phone: nil, in_partner_context: false)
      case payload
      when Array
        payload.map { |item| redact_viari_payload(item, contact_phone: contact_phone, in_partner_context: in_partner_context) }
      when Hash
        payload.each_with_object({}) do |(k, v), acc|
          key_str = k.to_s
          if !in_partner_context && VIARI_PHONE_KEYS.include?(key_str)
            acc[k] = nil
            next
          end

          if key_str == 'textoWhatsapp' && v.is_a?(String)
            acc[k] = scrub_phone_from_text(v, contact_phone)
            next
          end

          child_partner_context = in_partner_context || VIARI_PARTNER_CONTAINER_KEYS.include?(key_str)
          acc[k] = redact_viari_payload(v, contact_phone: contact_phone, in_partner_context: child_partner_context)
        end
      else
        payload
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

    def fetch_key(hash, key)
      hash.key?(key) ? hash[key] : hash[key.to_s]
    end
    private_class_method :fetch_key

    def has_key?(hash, key)
      hash.key?(key) || hash.key?(key.to_s)
    end
    private_class_method :has_key?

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
    private_class_method :write_key
  end
end
