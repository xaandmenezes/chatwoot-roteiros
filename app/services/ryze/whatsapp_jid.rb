module Ryze::WhatsappJid
  UNIQUE_INDEX_NAME = 'index_conversations_on_inbox_id_and_whatsapp_jid'.freeze
  UMBLER_MARKER_KEYS = %w[
    umbler_historical_import
    umbler_chat_id
    umbler_import_batch_id
    umbler_import_batch_ids
    umbler_imported_chat_ids
    umbler_contact_id
  ].freeze

  module_function

  def node
    Arel::Nodes::InfixOperation.new(
      '->>',
      Conversation.arel_table[:additional_attributes],
      Arel::Nodes.build_quoted('whatsapp_jid')
    )
  end

  def blank_condition
    jid = node
    jid.eq(nil).or(jid.eq(''))
  end

  def present_condition
    jid = node
    jid.not_eq(nil).and(jid.not_eq(''))
  end

  def in_condition(jids)
    present_condition.and(node.in(jids))
  end

  def expand_candidates(jids)
    normalizer = Whatsapp::PhoneNormalizers::BrazilPhoneNormalizer.new
    Array(jids).flat_map { |jid| candidates_for_jid(jid, normalizer) }.uniq
  end

  def candidates_for_jid(jid, normalizer)
    return [] unless jid.is_a?(String) && jid.present?
    return [jid] unless jid.end_with?('@s.whatsapp.net')

    digits = jid.delete_suffix('@s.whatsapp.net')
    normalizer.contact_candidates(digits).map { |candidate| "#{candidate}@s.whatsapp.net" }
  end

  def umbler_marked?(attributes)
    attributes.is_a?(Hash) && UMBLER_MARKER_KEYS.any? { |key| attributes[key].present? }
  end

  def group_conversation?(conversation)
    return false unless conversation

    conversation_identifiers(conversation).any? { |value| group_identifier?(value) }
  end

  def conversation_identifiers(conversation)
    [
      conversation.additional_attributes&.dig('whatsapp_jid'),
      conversation.contact_inbox&.source_id,
      conversation.contact&.identifier
    ]
  end

  def group_identifier?(value)
    Ryze::GroupConversations.group_jid?(value) || (value.is_a?(String) && value.end_with?('@g.us'))
  end

  def duplicate_index_error?(error)
    error.message.include?(UNIQUE_INDEX_NAME)
  end

  def persist_without_callbacks(conversation, jid)
    attributes = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.dup : {}
    updated = attributes.merge('whatsapp_jid' => jid)
    Conversation.transaction(requires_new: true) do
      # Use update_columns so Conversation callbacks, broadcasts, webhooks, and updated_at churn never fire.
      # rubocop:disable Rails/SkipsModelValidations
      conversation.update_columns(additional_attributes: updated)
      # rubocop:enable Rails/SkipsModelValidations
    end
    true
  rescue ActiveRecord::RecordNotUnique => e
    raise unless duplicate_index_error?(e)

    false
  end
end
