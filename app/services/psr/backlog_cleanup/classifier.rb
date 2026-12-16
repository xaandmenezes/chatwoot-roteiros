class Psr::BacklogCleanup::Classifier
  VIARI_LABEL_PREFIX = 'viari-'.freeze
  GROUP_JID_SUFFIX = '@g.us'.freeze

  Decision = Data.define(:action, :reason, :activity_at, :last_message_type, :last_chat_message_at)

  def initialize(config:, reference_date:)
    @reference_date = reference_date
    @protected_labels = config[:protected_labels].to_set
    @older_than_cutoff = config[:reference_at] - config[:older_than_days].days
    agent_days = config[:agent_last_older_than_days]
    @agent_last_cutoff = agent_days.nil? ? nil : config[:reference_at] - agent_days.days
  end

  def classify(conversation, chunk_data)
    last_message = chunk_data.last_messages[conversation.id]
    activity_at = last_message&.fetch(:created_at) || conversation.last_activity_at || conversation.created_at

    protection = protection_reason(conversation, chunk_data)
    return build_decision(:keep, protection, activity_at, last_message) if protection

    action, reason = evaluate_activity(activity_at, last_message&.fetch(:message_type))
    build_decision(action, reason, activity_at, last_message)
  end

  private

  def protection_reason(conversation, chunk_data)
    return 'protected_group' if group_conversation?(conversation)
    return 'protected_funnel_stage' if conversation.psr_funnel_stage_id.present?
    return 'protected_viari' if viari_protected?(conversation, chunk_data)
    return 'protected_future_travel_date' if future_travel_date?(conversation.contact)
    return 'protected_label' if protected_label?(conversation, chunk_data)

    nil
  end

  def group_conversation?(conversation)
    group_identifiers(conversation).any? { |value| value.is_a?(String) && value.end_with?(GROUP_JID_SUFFIX) }
  end

  def group_identifiers(conversation)
    attrs = conversation.additional_attributes
    [
      attrs.is_a?(Hash) ? attrs['whatsapp_jid'] : nil,
      conversation.contact_inbox&.source_id,
      conversation.contact&.identifier
    ]
  end

  def viari_protected?(conversation, chunk_data)
    return true if chunk_data.viari_contact_ids.include?(conversation.contact_id)

    viari_prefix?(chunk_data.conversation_labels[conversation.id]) ||
      viari_prefix?(chunk_data.contact_labels[conversation.contact_id])
  end

  def viari_prefix?(labels)
    labels.present? && labels.any? { |label| label.start_with?(VIARI_LABEL_PREFIX) }
  end

  def future_travel_date?(contact)
    attrs = contact&.custom_attributes
    return false unless attrs.is_a?(Hash)

    start_date = Psr::TravelDates::DateNormalizer.parse(attrs[Psr::TravelDates::DateNormalizer::START_KEY])
    end_date = Psr::TravelDates::DateNormalizer.parse(attrs[Psr::TravelDates::DateNormalizer::END_KEY])
    date_on_or_after_reference?(end_date) || date_on_or_after_reference?(start_date)
  end

  def date_on_or_after_reference?(date)
    date.present? && date >= @reference_date
  end

  def protected_label?(conversation, chunk_data)
    return false if @protected_labels.empty?

    contact_labels = chunk_data.contact_labels[conversation.contact_id]
    conv_labels = chunk_data.conversation_labels[conversation.id]
    contact_labels&.intersect?(@protected_labels) || conv_labels&.intersect?(@protected_labels) || false
  end

  def evaluate_activity(activity_at, last_msg_type)
    return [:resolve, 'stale_inactive'] if stale_inactive?(activity_at)
    return [:keep, 'kept_recent'] unless within_agent_last_window?(activity_at)
    return [:resolve, 'agent_last_stale'] if last_msg_type == 'outgoing'

    [:keep, 'kept_awaiting_agent_reply']
  end

  def stale_inactive?(activity_at)
    activity_at.present? && activity_at <= @older_than_cutoff
  end

  def within_agent_last_window?(activity_at)
    @agent_last_cutoff.present? && activity_at.present? && activity_at <= @agent_last_cutoff
  end

  def build_decision(action, reason, activity_at, last_message)
    Decision.new(
      action: action,
      reason: reason,
      activity_at: activity_at,
      last_message_type: last_message&.fetch(:message_type),
      last_chat_message_at: last_message&.fetch(:created_at)
    )
  end
end
