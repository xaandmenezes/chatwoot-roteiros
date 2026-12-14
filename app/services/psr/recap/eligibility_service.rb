class Psr::Recap::EligibilityService
  FEATURE = 'recap'.freeze
  INACTIVE_AFTER = 30.days
  MIN_INITIAL_SUBSTANTIVE_MESSAGES = 6
  MIN_INITIAL_AUDIO_TRANSCRIPTS = 2
  MIN_INITIAL_SUBSTANTIVE_CHARS = 1_200
  MIN_DELTA_SUBSTANTIVE_MESSAGES = 3
  MIN_DELTA_AUDIO_TRANSCRIPTS = 1
  MIN_DELTA_SUBSTANTIVE_CHARS = 300
  COOLDOWN = 5.minutes
  MAX_CONVERSATION_DAILY_UPDATES = 4
  FULL_REFRESH_EVERY = 8
  INITIAL_SCAN_LIMIT = 60
  DELTA_SCAN_LIMIT = 30
  MIN_SUBSTANTIVE_TEXT_LENGTH = 4
  VOICE_PREFIX = '[Voice Message]'.freeze
  ATTACHMENT_PLACEHOLDER = '[Attachment]'.freeze
  ACCENTED_CHARS = Psr::TravelDates::HeuristicFilter::ACCENTED_CHARS
  PLAIN_CHARS = Psr::TravelDates::HeuristicFilter::PLAIN_CHARS
  MICRO_FILLERS = [
    'ok', 'okay', 'sim', 'nao', 'blz', 'beleza', 'obrigado', 'obrigada', 'valeu', 'brigado', 'brigada',
    'show', 'top', 'legal', 'perfeito', 'certo', 'entendi', 'combinado', 'oi', 'ola', 'bom dia',
    'boa tarde', 'boa noite', 'tudo bem', 'ta', 'ta bom', 'tabom', 'pode ser', 'beijo', 'beijos', 'abraco', 'abracos'
  ].to_set.freeze

  def self.substantive_message?(message)
    eligible_public_message?(message) && substantive_text?(Psr::Ai::MessageContent.text_for(message))
  end

  def self.eligible_public_message?(message)
    return false unless message.present? && !message.deleted && !message.private?
    return false unless message.incoming? || message.outgoing?

    !forwarded_message?(message)
  end

  def self.forwarded_message?(message)
    message.content_attributes.is_a?(Hash) && message.content_attributes['forwarded_message_id'].present?
  end

  def self.audio_transcript_text?(text)
    text.is_a?(String) && text.start_with?(VOICE_PREFIX) && text.delete_prefix(VOICE_PREFIX).strip.present?
  end

  def self.substantive_text?(text)
    return false if text.blank? || text == ATTACHMENT_PLACEHOLDER
    return true if audio_transcript_text?(text)

    normalized = text.to_s.downcase.tr(ACCENTED_CHARS, PLAIN_CHARS).gsub(/[^a-z0-9\s]/, ' ').squeeze(' ').strip
    normalized.length >= MIN_SUBSTANTIVE_TEXT_LENGTH && MICRO_FILLERS.exclude?(normalized)
  end

  def initialize(conversation, settings: nil, ignore_updating: false)
    @conversation = conversation
    @account = conversation.account
    @settings = settings || Psr::Ai::Settings.new(@account)
    @recap = conversation.psr_conversation_recap
    @ignore_updating = ignore_updating
  end

  def evaluate
    reason = static_ineligibility_reason
    return { eligible: false, reason: reason } if reason

    @recap&.summary_text.present? ? evaluate_subsequent : evaluate_initial
  end

  private

  def static_ineligibility_reason
    config_ineligibility_reason || conversation_status_reason || recap_state_reason
  end

  def config_ineligibility_reason
    return :group if Psr::MessageEligibility.group_conversation?(@conversation)
    return :not_configured unless @settings.feature_configured_fast?(FEATURE)
    return :disabled unless @settings.auto_recap_enabled?

    nil
  end

  def conversation_status_reason
    return :not_open unless @conversation.open?
    return :lost_stage if @conversation.psr_funnel_stage&.role == 'lost'
    return :inactive if inactive_conversation?

    nil
  end

  def recap_state_reason
    return :already_updating if actively_updating_locked?
    return :past_trip if past_trip_without_new_activity?

    nil
  end

  def actively_updating_locked?
    return false if @ignore_updating

    @recap&.actively_updating? == true
  end

  def inactive_conversation?
    activity_time = @conversation.last_activity_at || @conversation.updated_at
    activity_time.present? && activity_time < INACTIVE_AFTER.ago
  end

  def past_trip_without_new_activity?
    contact = @conversation.contact
    return false unless Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact)

    cutoff = past_trip_end_date(contact)&.end_of_day
    return true unless cutoff

    !substantive_incoming_after?(cutoff)
  end

  def past_trip_end_date(contact)
    dates = Psr::TravelDates::DateNormalizer.contact_dates(contact)
    Psr::TravelDates::DateNormalizer.parse(dates[Psr::TravelDates::DateNormalizer::END_KEY]) ||
      Psr::TravelDates::DateNormalizer.parse(dates[Psr::TravelDates::DateNormalizer::START_KEY])
  end

  def substantive_incoming_after?(cutoff)
    scope = @conversation.messages
                         .where(message_type: :incoming, private: false)
                         .not_forwarded
                         .where(Message.arel_table[:created_at].gt(cutoff))
    Psr::Ai::MessageContent.preload_for(scope).reorder(created_at: :desc, id: :desc).limit(DELTA_SCAN_LIMIT).any? do |message|
      self.class.substantive_message?(message)
    end
  end

  def evaluate_subsequent
    cap_reason = subsequent_cap_reason
    return { eligible: false, reason: cap_reason } if cap_reason

    metrics = measure_messages(load_delta_messages)
    return { eligible: false, reason: :insufficient_delta } unless delta_threshold_met?(metrics)

    mode = @recap.incremental_updates_count >= FULL_REFRESH_EVERY ? :full : :incremental
    { eligible: true, mode: mode, reason: nil }
  end

  def subsequent_cap_reason
    return :cooldown if @recap.generated_at.present? && @recap.generated_at > COOLDOWN.ago
    return :conv_daily_cap if @recap.daily_updates_for(Date.current) >= MAX_CONVERSATION_DAILY_UPDATES
    return :account_daily_cap if account_daily_cap_reached?

    nil
  end

  def evaluate_initial
    return { eligible: false, reason: :account_daily_cap } if account_daily_cap_reached?

    messages = Psr::Ai::MessageContent.preload_for(public_messages_scope).reorder(created_at: :desc, id: :desc).limit(INITIAL_SCAN_LIMIT).to_a
    return { eligible: false, reason: :not_bilateral } unless bilateral_dialogue?(messages)
    return { eligible: false, reason: :below_depth } unless initial_threshold_met?(measure_messages(messages))

    { eligible: true, mode: :full, reason: nil }
  end

  def account_daily_cap_reached?
    Psr::Recap::TriggerService.account_daily_count(@account) >= @settings.recap_daily_account_limit
  end

  def load_delta_messages
    scope = Psr::Ai::MessageContent.delta_messages_scope(@conversation, after_message_id: @recap.last_message_id)
    Psr::Ai::MessageContent.preload_for(scope).reorder(created_at: :desc, id: :desc).limit(DELTA_SCAN_LIMIT).to_a
  end

  def public_messages_scope
    @conversation.messages.where(message_type: Psr::Ai::MessageContent::ELIGIBLE_MESSAGE_TYPES, private: false).not_forwarded
  end

  def bilateral_dialogue?(messages)
    has_incoming = messages.any? { |msg| msg.incoming? && content_bearing_message?(msg) }
    has_human_outgoing = messages.any? { |msg| msg.outgoing? && msg.sender_type == 'User' && content_bearing_message?(msg) }
    has_incoming && has_human_outgoing
  end

  def content_bearing_message?(message)
    return false unless self.class.eligible_public_message?(message)

    text = Psr::Ai::MessageContent.text_for(message)
    text.present? && text != ATTACHMENT_PLACEHOLDER
  end

  def measure_messages(messages)
    metrics = { substantive: 0, audios: 0, chars: 0 }
    messages.each do |message|
      next unless self.class.eligible_public_message?(message)

      text = Psr::Ai::MessageContent.text_for(message)
      next unless self.class.substantive_text?(text)

      metrics[:substantive] += 1
      metrics[:audios] += 1 if self.class.audio_transcript_text?(text)
      metrics[:chars] += text.strip.length
    end
    metrics
  end

  def delta_threshold_met?(metrics)
    metrics[:substantive] >= MIN_DELTA_SUBSTANTIVE_MESSAGES ||
      metrics[:audios] >= MIN_DELTA_AUDIO_TRANSCRIPTS ||
      metrics[:chars] >= MIN_DELTA_SUBSTANTIVE_CHARS
  end

  def initial_threshold_met?(metrics)
    metrics[:substantive] >= MIN_INITIAL_SUBSTANTIVE_MESSAGES ||
      metrics[:audios] >= MIN_INITIAL_AUDIO_TRANSCRIPTS ||
      metrics[:chars] >= MIN_INITIAL_SUBSTANTIVE_CHARS
  end
end
