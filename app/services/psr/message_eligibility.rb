class Psr::MessageEligibility
  def self.eligible_message?(message)
    return false unless incoming_api_message?(message)

    conversation = message.conversation
    conversation.present? && !group_conversation?(conversation)
  end

  def self.incoming_api_message?(message)
    return false unless message.present? && !message.private? && !message.historical_import?

    message.incoming? && matching_ryze_inbox?(message.inbox)
  end

  def self.matching_ryze_inbox?(inbox)
    return false unless inbox&.api?

    configured = Integer(ENV.fetch('RYZE_INBOX_ID', ''), 10, exception: false)
    configured.nil? || !configured.positive? || inbox.id == configured
  end

  def self.group_conversation?(conversation)
    return true if Ryze::GroupConversations.group?(conversation)

    jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
    source_id = conversation.contact_inbox&.source_id
    identifier = conversation.contact&.identifier
    [jid, source_id, identifier].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
  end
end
