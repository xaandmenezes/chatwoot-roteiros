class Psr::ApplyTagAttributionJob < ApplicationJob
  queue_as :default

  def perform(conversation_id)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    conversation = Conversation.find_by(id: conversation_id)
    return unless conversation && !Psr::MessageEligibility.group_conversation?(conversation)
    return if higher_or_equal_attribution?(conversation)

    resolved = Psr::TagOriginResolver.resolve(conversation.label_list, account: conversation.account)
    return unless resolved

    result = Psr::StructuredAttributionService.call(
      conversation: conversation,
      resolution_method: 'tag_map',
      attributes: tag_attributes(conversation, resolved)
    )
    Psr::LabelMetadataSyncService.call(conversation: conversation) if result.attribution.present?
  end

  private

  def higher_or_equal_attribution?(conversation)
    existing = conversation.psr_conversation_attribution
    existing.present? && existing.confidence >= Psr::ConversationAttribution::CONFIDENCE_BY_METHOD['tag_map']
  end

  def tag_attributes(conversation, resolved)
    {
      origin_channel: resolved.origin_channel,
      origin_label: resolved.origin_label,
      utm_source: resolved.source,
      utm_medium: resolved.medium,
      message_at: first_inbound_at(conversation) || conversation.created_at,
      evidence: {
        'layer' => 'tag_map',
        'tag' => resolved.tag,
        'canonical_label' => resolved.origin_label
      }.compact
    }
  end

  def first_inbound_at(conversation)
    conversation.messages.incoming.where(private: false).reorder(:id).first&.created_at
  end
end
