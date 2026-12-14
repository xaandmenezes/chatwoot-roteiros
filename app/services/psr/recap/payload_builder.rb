class Psr::Recap::PayloadBuilder
  def self.api_payload(conversation, recap, settings:, eligibility:)
    recap_attributes(recap).merge(
      conversation_id: conversation.display_id,
      configured: settings.feature_configured_fast?('recap'),
      auto_enabled: settings.auto_recap_enabled?,
      eligible: eligibility[:eligible] == true,
      skip_reason: eligibility[:reason]&.to_s
    )
  end

  def self.broadcast_event(event)
    conv, recap = event.data.values_at(:conversation, :recap)
    payload = broadcast(conv, recap)
    payload[:pending_travel_dates_suggestion] = event.data[:pending_travel_dates_suggestion] if event.data.key?(:pending_travel_dates_suggestion)
    payload
  end

  def self.broadcast(conversation, recap)
    {
      conversation_id: conversation.display_id,
      summary_text: recap.summary_text,
      status: recap.status,
      generated_at: recap.generated_at&.utc&.iso8601,
      last_message_id: recap.last_message_id,
      last_error: recap.last_error
    }
  end

  def self.recap_attributes(recap)
    return { summary_text: nil, status: 'idle', generated_at: nil, last_message_id: nil } unless recap

    {
      summary_text: recap.summary_text,
      status: recap.status,
      generated_at: recap.generated_at&.utc&.iso8601,
      last_message_id: recap.last_message_id
    }
  end

  private_class_method :recap_attributes
end
