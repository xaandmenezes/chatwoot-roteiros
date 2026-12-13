module Contacts::PiiEventRedactor
  CONTACT_EVENTS = %w[contact.created contact.updated contact.merged contact.deleted].freeze
  CONVERSATION_EVENTS = %w[
    conversation.created conversation.updated conversation.status_changed
    conversation.read conversation.contact_changed assignee.changed team.changed
  ].freeze
  MESSAGE_EVENTS = %w[message.created message.updated].freeze

  module_function

  def redact_event_payload(event_name, data)
    return data unless data.is_a?(Hash)

    name = event_name.to_s
    return Contacts::PiiPayloadRedactor.redact_contact_hash(data) if CONTACT_EVENTS.include?(name)
    return redact_conversation_hash(data) if CONVERSATION_EVENTS.include?(name)
    return redact_message_hash(data) if MESSAGE_EVENTS.include?(name)

    data
  end

  def redact_message_hash(data)
    return data unless data.is_a?(Hash)

    result = data.deep_dup
    sym = helper.symbol_hash?(result, :id, :sender, :conversation)
    redact_message_sender!(result, sym: sym)
    redact_message_conversation!(result)
    attachments = helper.fetch_key(result, :attachments)
    helper.write_key(result, :attachments, attachments.map { |att| helper.redact_attachment_hash(att) }, sym: sym) if attachments.is_a?(Array)
    result
  end

  def redact_conversation_hash(data)
    return data unless data.is_a?(Hash)

    result = data.deep_dup
    sym = helper.symbol_hash?(result, :id, :meta, :contact_inbox)
    redact_conversation_meta!(result)
    redact_conversation_inbox!(result, sym: sym)
    redact_conversation_messages!(result, sym: sym)
    result
  end

  def helper
    Contacts::PiiPayloadRedactor
  end
  private_class_method :helper

  def redact_message_sender!(result, sym:)
    sender = helper.fetch_key(result, :sender)
    return unless sender.is_a?(Hash)
    return unless helper.fetch_key(sender, :type).to_s == 'contact' || helper.fetch_key(result, :sender_type).to_s == 'Contact'

    helper.write_key(result, :sender, helper.redact_contact_hash(sender), sym: sym)
  end
  private_class_method :redact_message_sender!

  def redact_message_conversation!(result)
    conv = helper.fetch_key(result, :conversation)
    return unless conv.is_a?(Hash) && helper.key?(conv, :contact_inbox)

    helper.write_key(conv, :contact_inbox, helper.redact_contact_inbox_hash(helper.fetch_key(conv, :contact_inbox)), sym: conv.key?(:contact_inbox))
  end
  private_class_method :redact_message_conversation!

  def redact_conversation_meta!(result)
    meta = helper.fetch_key(result, :meta)
    return unless meta.is_a?(Hash) && helper.key?(meta, :sender)

    helper.write_key(meta, :sender, helper.redact_contact_hash(helper.fetch_key(meta, :sender)), sym: meta.key?(:sender))
  end
  private_class_method :redact_conversation_meta!

  def redact_conversation_inbox!(result, sym:)
    return unless helper.key?(result, :contact_inbox)

    channel_type = helper.fetch_key(result, :channel) || result.dig(:meta, :channel) || result.dig('meta', 'channel')
    helper.write_key(result, :contact_inbox, helper.redact_contact_inbox_hash(helper.fetch_key(result, :contact_inbox), channel_type: channel_type),
                     sym: sym)
  end
  private_class_method :redact_conversation_inbox!

  def redact_conversation_messages!(result, sym:)
    messages = helper.fetch_key(result, :messages)
    helper.write_key(result, :messages, messages.map { |m| redact_message_hash(m) }, sym: sym) if messages.is_a?(Array)

    last_msg = helper.fetch_key(result, :last_non_activity_message)
    helper.write_key(result, :last_non_activity_message, redact_message_hash(last_msg), sym: sym) if last_msg.is_a?(Hash)
  end
  private_class_method :redact_conversation_messages!
end
