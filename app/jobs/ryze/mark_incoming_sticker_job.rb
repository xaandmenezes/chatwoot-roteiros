class Ryze::MarkIncomingStickerJob < ApplicationJob
  class RetryableLookupError < StandardError; end

  queue_as :default

  retry_on RetryableLookupError,
           wait: ->(executions) { [2, 5, 10, 20][executions - 1] || 20 },
           attempts: 4

  def perform(inbox_id, chat_ids, source_id, animated = nil)
    inbox = Inbox.find_by(id: inbox_id)
    return unless valid_target?(inbox, chat_ids, source_id)

    message = resolve_message(inbox, chat_ids, source_id)
    raise RetryableLookupError unless message
    return if group_conversation?(message.conversation)

    mark_sticker!(message, ActiveModel::Type::Boolean.new.cast(animated) || false)
  end

  private

  def valid_target?(inbox, chat_ids, source_id)
    inbox&.api? && source_id.present? && Array(chat_ids).none? { |id| id.to_s.end_with?('@g.us') }
  end

  def resolve_message(inbox, chat_ids, source_id)
    resolved = Ryze::ConversationResolver.new(inbox: inbox, chat_ids: chat_ids, source_id: source_id).resolve.message
    return resolved if resolved

    inbox.messages.incoming.where(account_id: inbox.account_id, private: false, source_id: source_id).first
  end

  def group_conversation?(conversation)
    return true unless conversation
    return true if Ryze::GroupConversations.group?(conversation)

    [conversation.additional_attributes&.[]('whatsapp_jid'), conversation.contact_inbox&.source_id].any? do |identifier|
      identifier.is_a?(String) && identifier.end_with?('@g.us')
    end
  end

  def mark_sticker!(message, animated)
    message.with_lock do
      next unless sticker_candidate?(message)

      attrs = (message.additional_attributes || {}).merge('ryze_sticker' => { 'animated' => animated })
      next if message.sticker? && message.additional_attributes == attrs

      message.update!(content_type: :sticker, additional_attributes: attrs)
    end
  end

  def sticker_candidate?(message)
    return false if message.deleted || message.content.present?

    attachments = message.attachments.to_a
    attachments.one? && attachments.first.image?
  end
end
