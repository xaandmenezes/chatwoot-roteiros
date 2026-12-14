class UmblerImport::ContactWriter
  def initialize(account:, inbox:, batch_id:, require_new_contact:)
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @require_new_contact = require_new_contact
  end

  def find_or_insert_contact!(existing, selection, timestamps)
    return [existing, false] if existing

    attrs = build_contact_attributes(selection, timestamps)
    # Use insert_all! to avoid Contact callbacks (CONTACT_CREATED, webhooks, ContactIpLookupJob).
    id = Contact.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    [Contact.find(id), true]
  rescue ActiveRecord::RecordNotUnique
    raise unless @require_new_contact

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(selection.phone_number)} already exists in account #{@account.id}; refusing to import"
  end

  def find_or_insert_contact_inbox!(contact, phone_number, created_at)
    source_id = UmblerImport::PhoneMatcher.primary_source_id(phone_number)
    candidates = UmblerImport::PhoneMatcher.source_id_candidates(phone_number)
    existing = @inbox.contact_inboxes.find_by(contact_id: contact.id, source_id: source_id) ||
               @inbox.contact_inboxes.where(contact_id: contact.id, source_id: candidates).order(:id).first ||
               @inbox.contact_inboxes.where(contact_id: contact.id).order(:id).find { |ci| !ci.source_id.to_s.end_with?('@g.us') }
    existing || insert_contact_inbox!(contact, source_id, phone_number, created_at)
  end

  private

  def build_contact_attributes(selection, timestamps)
    raw_contact = selection.chat['contact'].is_a?(Hash) ? selection.chat['contact'] : {}
    name = raw_contact['name'].to_s.strip.presence || selection.phone_number
    {
      account_id: @account.id, name: name.truncate(ApplicationRecord::MAX_STRING_COLUMN_LENGTH, omission: ''),
      phone_number: selection.phone_number, identifier: UmblerImport::PhoneMatcher.primary_source_id(selection.phone_number),
      contact_type: Contact.contact_types[:lead], last_activity_at: timestamps[:last_activity_at], custom_attributes: {},
      created_at: timestamps[:contact_created_at], updated_at: timestamps[:last_activity_at],
      additional_attributes: {
        'umbler_historical_import' => true, 'umbler_import_batch_id' => @batch_id,
        'umbler_contact_id' => raw_contact['id'].to_s.presence
      }.compact
    }
  end

  def insert_contact_inbox!(contact, source_id, phone_number, created_at)
    attrs = {
      contact_id: contact.id, inbox_id: @inbox.id, source_id: source_id,
      hmac_verified: false, pubsub_token: ContactInbox.generate_unique_secure_token,
      created_at: created_at, updated_at: created_at
    }
    id = ContactInbox.insert_all!([attrs], returning: %w[id]).rows.first.first # rubocop:disable Rails/SkipsModelValidations
    ContactInbox.find(id)
  rescue ActiveRecord::RecordNotUnique
    raise unless @require_new_contact

    raise UmblerImport::ChatSelector::ExistingContactError,
          "Contact #{UmblerImport::PhoneMatcher.mask(phone_number)} already exists in inbox #{@inbox.id}; refusing to import"
  end
end
