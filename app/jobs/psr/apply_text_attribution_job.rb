class Psr::ApplyTextAttributionJob < ApplicationJob
  queue_as :default

  def perform(message_id)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    message = Message.find_by(id: message_id)
    return unless Psr::MessageEligibility.eligible_message?(message)
    return if message.content.to_s.match?(Messages::MessageBuilder::REF_CODE_PATTERN)

    match = Psr::TextRuleMatcher.match(message.content)
    return unless match

    Psr::StructuredAttributionService.call(
      conversation: message.conversation,
      resolution_method: 'attribution_rule',
      attributes: attribution_attributes(message, match)
    )
  end

  private

  def attribution_attributes(message, match)
    {
      origin_channel: origin_channel_for(match),
      utm_source: match.source,
      utm_medium: match.medium,
      utm_campaign: match.campaign,
      utm_content: match.content,
      passeio: match.passeio,
      message_at: message.created_at,
      evidence: {
        'layer' => 'attribution_rule',
        'rule_name' => match.name,
        'rule_type' => match.rule_type,
        'match_mode' => match.match_mode,
        'pattern' => match.pattern,
        'message_id' => message.id
      }.compact
    }
  end

  def origin_channel_for(match)
    return 'meta_ads' if match.rule_type == 'text_marker'

    match.source.presence || 'attribution_rule'
  end
end
