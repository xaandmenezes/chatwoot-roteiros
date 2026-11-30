class Ryze::ApplyAdOriginJob < ApplicationJob
  class RetryableLookupError < StandardError; end

  queue_as :default

  retry_on RetryableLookupError,
           wait: ->(executions) { [2, 5, 10, 20, 40, 60][executions - 1] || 60 },
           attempts: 6

  def perform(inbox_id, chat_ids, source_id, attribution, referral = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    inbox = Inbox.find_by(id: inbox_id)
    return unless inbox&.api?

    result = Ryze::ConversationResolver.new(inbox: inbox, chat_ids: chat_ids, source_id: source_id).resolve
    raise RetryableLookupError if retry_lookup?(result, source_id)

    performed = Psr::LeadAttributionService.new(
      contact: result.contact || result.conversation.contact,
      conversation: result.conversation,
      message: result.message,
      attribution: attribution,
      referral: referral
    ).perform
    enqueue_enrichment(performed, result, attribution)
  end

  private

  def retry_lookup?(result, source_id)
    return true if result&.conversation.blank?

    source_id.present? && result.message.blank? && executions < 6
  end

  def enqueue_enrichment(performed, result, attribution)
    return unless performed

    contact = result.contact || result.conversation.contact
    Ryze::EnrichAdOriginJob.perform_later(contact.id, result.conversation.id, attribution) if contact
  end
end
