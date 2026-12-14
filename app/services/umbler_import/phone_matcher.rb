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

  def self.contact_exists?(account, e164_phone, inbox: nil)
    existing_contacts(account, e164_phone, inbox: inbox).exists?
  end

  def self.mask(phone)
    normalized = normalize(phone)
    return 'unknown' unless normalized
    return "#{normalized[0, 3]}****" if normalized.length <= 7

    "#{normalized[0, 5]}****#{normalized[-4, 4]}"
  end
end
