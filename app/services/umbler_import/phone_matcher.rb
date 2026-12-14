class UmblerImport::PhoneMatcher
  E164_REGEX = /\A\+[1-9]\d{7,14}\z/
  DIGITS_ONLY_REGEX = /\A[1-9]\d{7,14}\z/

  def self.normalize(raw_phone)
    cleaned = raw_phone.to_s.strip.gsub(/[\s\-().]/, '')
    return if cleaned.blank?

    cleaned = "+#{cleaned}" if cleaned.match?(DIGITS_ONLY_REGEX)
    cleaned if cleaned.match?(E164_REGEX)
  end

  def self.candidates(e164_phone)
    normalized = normalize(e164_phone)
    return [] unless normalized

    digits = normalized.delete_prefix('+')
    Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new.contact_candidates(digits).map { |candidate| "+#{candidate}" }.uniq
  end

  def self.canonical_key(e164_phone)
    normalized = normalize(e164_phone)
    raise ArgumentError, 'Invalid E.164 phone number' unless normalized

    digits = normalized.delete_prefix('+')
    "+#{Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new.normalize(digits)}"
  end

  def self.primary_source_id(e164_phone)
    normalized = normalize(e164_phone)
    raise ArgumentError, 'Invalid E.164 phone number' unless normalized

    normalized.delete_prefix('+')
  end

  def self.source_id_candidates(e164_phone)
    candidates(e164_phone).flat_map do |phone|
      digits = phone.delete_prefix('+')
      [digits, phone, "#{digits}@s.whatsapp.net"]
    end.uniq
  end

  def self.existing_contacts(account, e164_phone, inbox: nil)
    phones = candidates(e164_phone)
    return Contact.none if phones.empty?

    identifiers = source_id_candidates(e164_phone)
    scope = account.contacts.where(phone_number: phones).or(account.contacts.where(identifier: identifiers))
    return scope unless inbox

    contact_ids_in_inbox = inbox.contact_inboxes.where(source_id: identifiers).select(:contact_id)
    scope.or(account.contacts.where(id: contact_ids_in_inbox))
  end

  def self.resolve_existing_contact(account, e164_phone, inbox: nil)
    contacts = existing_contacts(account, e164_phone, inbox: inbox).order(:id).limit(20).to_a
    return contacts.first if contacts.size <= 1

    pick_preferred_contact(account, contacts, e164_phone, inbox: inbox)
  end

  def self.contact_exists?(account, e164_phone, inbox: nil)
    existing_contacts(account, e164_phone, inbox: inbox).exists?
  end

  def self.mask(phone)
    normalized = normalize(phone)
    return 'unknown' unless normalized
    return "#{normalized[0, 3]}****" if normalized.length <= 7

    "#{normalized[0, 5]}****#{normalized[-4, 4]}"
  end

  class << self
    private

    def pick_preferred_contact(account, contacts, e164_phone, inbox:)
      if inbox
        matched = preferred_in_inbox(account, contacts.index_by(&:id), e164_phone, inbox)
        return matched if matched
      end

      preferred_by_exact_match(contacts, e164_phone) || contacts.first
    end

    def preferred_in_inbox(account, by_id, e164_phone, inbox)
      preferred_by_open_conversation(account, by_id, inbox) || preferred_by_contact_inbox(by_id, e164_phone, inbox)
    end

    def preferred_by_exact_match(contacts, e164_phone)
      exact_phone = normalize(e164_phone)
      exact_id = exact_phone&.delete_prefix('+')
      contacts.find { |contact| contact.phone_number == exact_phone || contact.identifier == exact_id }
    end

    def preferred_by_open_conversation(account, by_id, inbox)
      open_conv = account.conversations
                         .where(inbox_id: inbox.id, contact_id: by_id.keys, status: :open)
                         .includes(:contact_inbox)
                         .order(last_activity_at: :desc, id: :desc)
                         .find { |conv| !group_conversation?(conv) }
      by_id[open_conv.contact_id] if open_conv
    end

    def preferred_by_contact_inbox(by_id, e164_phone, inbox)
      primary_sid = primary_source_id(e164_phone)
      ci = inbox.contact_inboxes.where(contact_id: by_id.keys, source_id: primary_sid).order(:id).first ||
           inbox.contact_inboxes.where(contact_id: by_id.keys).order(:id).find { |item| !item.source_id.to_s.end_with?('@g.us') }
      by_id[ci.contact_id] if ci
    end

    def group_conversation?(conversation)
      jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
      source_id = conversation.contact_inbox&.source_id
      [jid, source_id].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
    end
  end
end
