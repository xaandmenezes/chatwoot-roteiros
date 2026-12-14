class Psr::TravelDates::AutoTriggerService
  ENABLED_ENV_KEY = 'PSR_AI_AUTO_TRAVEL_DATES_ENABLED'.freeze
  ATTEMPTS_KEY = 'psr_travel_dates_auto_attempts'.freeze
  MAX_AUTO_ATTEMPTS = 2
  DEBOUNCE_WAIT = 45.seconds
  DEBOUNCE_TTL = 60
  DEBOUNCE_KEY_PREFIX = 'PSR_TRAVEL_DATES_DEBOUNCE:'.freeze
  RESCHEDULE_KEY_PREFIX = 'PSR_TRAVEL_DATES_RESCHEDULE:'.freeze
  RESCHEDULE_TTL = 10.minutes.to_i

  def self.enabled?(account = nil)
    return Psr::Ai::Settings.new(account).auto_travel_dates_enabled? if account.present?

    ENV[ENABLED_ENV_KEY] == 'true'
  end

  def self.enqueue_for_message(message)
    return false unless Psr::MessageEligibility.eligible_message?(message)
    return false unless enabled?(message.conversation.account)

    enqueue_for_conversation(message.conversation, text: message.content)
  end

  def self.enqueue_for_transcription(transcription)
    return false unless transcription&.completed?

    message = transcription.attachment&.message
    return false unless Psr::MessageEligibility.eligible_message?(message)
    return false unless enabled?(message.conversation.account)

    enqueue_for_conversation(message.conversation, text: transcription.text)
  end

  def self.enqueue_for_conversation(conversation, text:)
    return false unless conversation && enabled?(conversation.account)

    matched = Psr::TravelDates::HeuristicFilter.match?(text)
    explicit_reschedule = Psr::TravelDates::HeuristicFilter.reschedule_match?(text)
    return record_pending_reschedule(conversation) if explicit_reschedule && !matched
    return false unless matched

    schedule_for_matched_conversation(conversation, explicit_reschedule: explicit_reschedule)
  end

  def self.attempts_for(conversation)
    conversation.additional_attributes&.dig(ATTEMPTS_KEY).to_i
  end

  def self.claim_attempt!(conversation)
    conversation.with_lock do
      current = attempts_for(conversation)
      return false if current >= MAX_AUTO_ATTEMPTS

      attrs = (conversation.additional_attributes || {}).merge(ATTEMPTS_KEY => current + 1)
      conversation.update!(additional_attributes: attrs)
      true
    end
  end

  def self.refund_attempt!(conversation)
    conversation.with_lock do
      current = attempts_for(conversation)
      return false unless current.positive?

      attrs = (conversation.additional_attributes || {}).merge(ATTEMPTS_KEY => current - 1)
      conversation.update!(additional_attributes: attrs)
      true
    end
  end

  def self.past_trip_dates?(contact)
    dates = Psr::TravelDates::DateNormalizer.contact_dates(contact)
    end_date = Psr::TravelDates::DateNormalizer.parse(dates[Psr::TravelDates::DateNormalizer::END_KEY])
    return end_date < Date.current if end_date

    start_date = Psr::TravelDates::DateNormalizer.parse(dates[Psr::TravelDates::DateNormalizer::START_KEY])
    start_date.present? && start_date < Date.current
  end

  def self.schedule_for_matched_conversation(conversation, explicit_reschedule:)
    reschedule = explicit_reschedule || pending_reschedule_flag?(conversation.id)
    return false unless eligible_conversation?(conversation, reschedule: reschedule)

    scheduled = schedule_debounced_job(conversation.id, reschedule: reschedule)
    clear_reschedule_flag(conversation.id) if scheduled && reschedule
    scheduled
  end

  def self.record_pending_reschedule(conversation)
    return false unless eligible_conversation?(conversation, reschedule: true)

    store_reschedule_flag(conversation.id)
    false
  end

  def self.eligible_conversation?(conversation, reschedule: false)
    return false unless conversation&.contact
    return false if dates_block_auto_extraction?(conversation.contact, reschedule: reschedule)
    return false if attempts_for(conversation) >= MAX_AUTO_ATTEMPTS

    Psr::Ai::Settings.new(conversation.account).configured_for?(Psr::TravelDates::ExtractorService::FEATURE)
  end

  def self.dates_block_auto_extraction?(contact, reschedule: false)
    return false unless Psr::TravelDates::DateNormalizer.dates_present?(contact)
    return false if past_trip_dates?(contact)
    return false if reschedule

    true
  end

  def self.reschedule_key(conversation_id)
    "#{RESCHEDULE_KEY_PREFIX}#{conversation_id}"
  end

  def self.store_reschedule_flag(conversation_id)
    Redis::Alfred.set(reschedule_key(conversation_id), '1', ex: RESCHEDULE_TTL)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
  end

  def self.pending_reschedule_flag?(conversation_id)
    Redis::Alfred.get(reschedule_key(conversation_id)).present?
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    false
  end

  def self.clear_reschedule_flag(conversation_id)
    Redis::Alfred.delete(reschedule_key(conversation_id))
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
  end

  def self.schedule_debounced_job(conversation_id, reschedule: false)
    debounce_key = "#{DEBOUNCE_KEY_PREFIX}#{conversation_id}"
    acquired = Redis::Alfred.set(debounce_key, '1', nx: true, ex: DEBOUNCE_TTL)
    return false unless acquired

    enqueue_extraction_job(conversation_id, reschedule: reschedule)
    true
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError, ActiveJob::EnqueueError => e
    release_debounce_key(debounce_key) if acquired
    Rails.logger.warn("[PSR::TravelDates] Could not schedule extraction for conversation #{conversation_id} (#{e.class})")
    false
  end

  def self.enqueue_extraction_job(conversation_id, reschedule: false)
    job = Psr::TravelDatesExtractionJob.set(wait: DEBOUNCE_WAIT)
    if reschedule
      job.perform_later(conversation_id, allow_existing_dates: true)
    else
      job.perform_later(conversation_id)
    end
  end

  def self.release_debounce_key(debounce_key)
    Redis::Alfred.delete(debounce_key)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
  end

  private_class_method :schedule_for_matched_conversation, :record_pending_reschedule, :eligible_conversation?,
                       :dates_block_auto_extraction?, :reschedule_key, :store_reschedule_flag,
                       :pending_reschedule_flag?, :clear_reschedule_flag, :schedule_debounced_job,
                       :enqueue_extraction_job, :release_debounce_key
end
