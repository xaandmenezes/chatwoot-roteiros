class ConversationReplyEmailJob < ApplicationJob
  queue_as :mailers

  def perform(conversation_id, last_queued_id)
    if Psr::OutboundEmailPolicy.user_emails_only?
      Redis::Alfred.delete(format(::Redis::Alfred::CONVERSATION_MAILER_KEY, conversation_id: conversation_id))
      return
    end

    conversation = Conversation.find(conversation_id)
    return unless conversation.account.active?

    if conversation.messages.incoming&.last&.content_type == 'incoming_email'
      ConversationReplyMailer.with(account: conversation.account).reply_without_summary(conversation, last_queued_id).deliver_later
    else
      ConversationReplyMailer.with(account: conversation.account).reply_with_summary(conversation, last_queued_id).deliver_later
    end

    Redis::Alfred.delete(format(::Redis::Alfred::CONVERSATION_MAILER_KEY, conversation_id: conversation.id))
  end
end
