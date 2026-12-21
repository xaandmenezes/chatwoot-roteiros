class Ryze::ConversationJidBinder
  def initialize(inbox:, event:)
    @inbox = inbox
    @event = event
  end

  def perform
    return false unless eligible_event?

    direct_ids = direct_chat_ids
    preferred_jid = select_preferred_jid(direct_ids)
    return false unless preferred_jid
    return false if jid_taken_in_inbox?(direct_ids)

    conversation = resolve_conversation
    return false unless bindable_conversation?(conversation)

    bind_conversation(conversation, preferred_jid, direct_ids)
  end

  private

  def eligible_event?
    configured_ryze_inbox? && @event.direct_chat? && !group_event?
  end

  def configured_ryze_inbox?
    return false unless @inbox&.api?

    configured_id = Integer(ENV.fetch('RYZE_INBOX_ID', ''), 10, exception: false)
    configured_id.present? && @inbox.id == configured_id
  end

  def group_event?
    @event.chat_ids.any? { |id| id.is_a?(String) && id.end_with?('@g.us') }
  end

  def direct_chat_ids
    @event.chat_ids.select { |id| id.is_a?(String) && id.match?(Ryze::OutgoingEditEligibility::DIRECT_JID) }.uniq
  end

  def select_preferred_jid(direct_ids)
    direct_ids.find { |id| id.end_with?('@s.whatsapp.net') } || direct_ids.first
  end

  def resolve_conversation
    Ryze::ConversationResolver.new(inbox: @inbox, chat_ids: @event.chat_ids, source_id: @event.source_id).resolve.conversation
  end

  def bindable_conversation?(conversation)
    return false unless conversation&.contact_inbox
    return false unless conversation.account_id == @inbox.account_id && conversation.inbox_id == @inbox.id
    return false if conversation.additional_attributes&.dig('whatsapp_jid').present?

    !group_conversation?(conversation)
  end

  def group_conversation?(conversation)
    identifiers = [
      conversation.contact_inbox&.source_id,
      conversation.contact&.identifier
    ]
    identifiers.any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
  end

  def bind_conversation(conversation, preferred_jid, direct_ids)
    conversation.contact_inbox.with_lock do
      conversation.with_lock do
        next false unless bindable_conversation?(conversation)
        next false if jid_taken_in_inbox?(direct_ids)

        attributes = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.dup : {}
        conversation.update!(additional_attributes: attributes.merge('whatsapp_jid' => preferred_jid))
        true
      end
    end
  end

  def jid_taken_in_inbox?(jids)
    @inbox.conversations
          .where(account_id: @inbox.account_id)
          .where(whatsapp_jid_node.in(jids))
          .exists?
  end

  def whatsapp_jid_node
    Arel::Nodes::InfixOperation.new(
      '->>',
      Conversation.arel_table[:additional_attributes],
      Arel::Nodes.build_quoted('whatsapp_jid')
    )
  end
end
