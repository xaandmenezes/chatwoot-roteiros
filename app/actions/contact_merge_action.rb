class ContactMergeAction
  include Events::Types
  pattr_initialize [:account!, :base_contact!, :mergee_contact!]

  MERGABLE_ATTRIBUTE_KEYS = %w[identifier name email phone_number additional_attributes custom_attributes].freeze
  NESTED_HASH_ATTRIBUTE_KEYS = %w[additional_attributes custom_attributes].freeze
  LEAD_ATTRIBUTION_KEYS = Psr::LeadAttributionService::CONTACT_DEFINITIONS.keys.freeze

  def perform
    # This case happens when an agent updates a contact email in dashboard,
    # while the contact also update his email via email collect box
    return @base_contact if base_contact.id == mergee_contact.id

    ActiveRecord::Base.transaction do
      validate_contacts
      merge_conversations
      merge_messages
      merge_contact_inboxes
      merge_contact_notes
      merge_calls
      merge_and_remove_mergee_contact
    end
    @base_contact
  end

  private

  def validate_contacts
    return if belongs_to_account?(@base_contact) && belongs_to_account?(@mergee_contact)

    raise StandardError, 'contact does not belong to the account'
  end

  def belongs_to_account?(contact)
    @account.id == contact.account_id
  end

  def merge_conversations
    Conversation.where(contact_id: @mergee_contact.id).update(contact_id: @base_contact.id)
  end

  def merge_contact_notes
    Note.where(contact_id: @mergee_contact.id, account_id: @mergee_contact.account_id).update(contact_id: @base_contact.id)
  end

  def merge_messages
    Message.where(sender: @mergee_contact).update(sender: @base_contact)
  end

  def merge_contact_inboxes
    ContactInbox.where(contact_id: @mergee_contact.id).update(contact_id: @base_contact.id)
  end

  def merge_calls
    # overridden in enterprise/app/actions/enterprise/contact_merge_action.rb
  end

  def merge_and_remove_mergee_contact
    @base_contact.reload
    mergee_labels = @mergee_contact.reload.label_list
    merged_attributes = build_merged_attributes

    @mergee_contact.destroy!
    Rails.configuration.dispatcher.dispatch(CONTACT_MERGED, Time.zone.now, contact: @base_contact)
    @base_contact.update!(merged_attributes)
    preserve_mergee_labels(mergee_labels)
  end

  def build_merged_attributes
    base_attributes = mergable_attributes(base_contact)
    mergee_attributes = mergable_attributes(mergee_contact)

    # attributes in base contact are given preference
    merged_attributes = mergee_attributes.deep_merge(base_attributes)
    merged_custom = merged_custom_attributes(
      base_attributes['custom_attributes'],
      mergee_attributes['custom_attributes']
    )
    if base_contact.custom_attributes.present? || merged_custom.present?
      merged_attributes['custom_attributes'] = merged_custom
    else
      merged_attributes.delete('custom_attributes')
    end
    merged_attributes['contact_type'] = higher_contact_type
    merged_attributes
  end

  def mergable_attributes(contact)
    attributes = contact.attributes.slice(*MERGABLE_ATTRIBUTE_KEYS)
    NESTED_HASH_ATTRIBUTE_KEYS.each do |key|
      attributes[key] = clean_blank_values(attributes[key]) if attributes[key].is_a?(Hash)
    end
    attributes.compact_blank
  end

  def clean_blank_values(hash)
    hash.each_with_object({}) do |(key, value), cleaned|
      cleaned_value = value.is_a?(Hash) ? clean_blank_values(value) : value
      cleaned[key] = cleaned_value unless cleaned_value != false && cleaned_value.blank?
    end
  end

  def merged_custom_attributes(base_custom, mergee_custom)
    base_attrs = base_custom || {}
    mergee_attrs = mergee_custom || {}

    if base_attrs['lead_origin_channel'].present?
      mergee_attrs = mergee_attrs.reject { |key, _| LEAD_ATTRIBUTION_KEYS.include?(key.to_s) }
    elsif mergee_attrs['lead_origin_channel'].present?
      base_attrs = base_attrs.reject { |key, _| LEAD_ATTRIBUTION_KEYS.include?(key.to_s) }
    end

    mergee_attrs.deep_merge(base_attrs)
  end

  def preserve_mergee_labels(mergee_labels)
    return if mergee_labels.blank?

    @base_contact.reload
    missing_labels = mergee_labels - @base_contact.label_list
    @base_contact.add_labels(missing_labels) if missing_labels.any?
  end

  def higher_contact_type
    [base_contact, mergee_contact].map(&:contact_type).max_by { |type| Contact.contact_types[type] }
  end
end

ContactMergeAction.prepend_mod_with('ContactMergeAction')
