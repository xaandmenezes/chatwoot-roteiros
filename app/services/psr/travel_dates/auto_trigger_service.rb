class Psr::TravelDates::AutoTriggerService
  ENABLED_ENV_KEY = 'PSR_AI_AUTO_TRAVEL_DATES_ENABLED'.freeze
  ATTEMPTS_KEY = 'psr_travel_dates_auto_attempts'.freeze
  MAX_AUTO_ATTEMPTS = 2
  DEBOUNCE_WAIT = 45.seconds
  DEBOUNCE_TTL = 60
  DEBOUNCE_KEY_PREFIX = 'PSR_TRAVEL_DATES_DEBOUNCE:'.freeze

  def self.enabled?
    ENV[ENABLED_ENV_KEY] == 'true'
  end

  def self.enqueue_for_message(message)
    return false unless enabled?
    return false unless Psr::MessageEligibility.eligible_message?(message)

    enqueue_for_conversation(message.conversation, text: message.content)
  end

  def self.enqueue_for_transcription(transcription)
    return false unless enabled? && transcription&.completed?

    message = transcription.attachment&.message
    return false unless Psr::MessageEligibility.eligible_message?(message)

    enqueue_for_conversation(message.conversation, text: transcription.text)
  end

  def self.enqueue_for_conversation(conversation, text:)
    return false unless enabled? && eligible_conversation?(conversation)
    return false unless Psr::TravelDates::HeuristicFilter.match?(text)

    schedule_debounced_job(conversation.id)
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

  def self.eligible_conversation?(conversation)
    return false unless conversation&.contact
    return false if Psr::TravelDates::DateNormalizer.dates_present?(conversation.contact)
    return false if attempts_for(conversation) >= MAX_AUTO_ATTEMPTS

    Psr::Ai::Settings.new(conversation.account).configured_for?(Psr::TravelDates::ExtractorService::FEATURE)
  end

  def self.schedule_debounced_job(conversation_id)
    debounce_key = "#{DEBOUNCE_KEY_PREFIX}#{conversation_id}"
    acquired = Redis::Alfred.set(debounce_key, '1', nx: true, ex: DEBOUNCE_TTL)
    return false unless acquired

    Psr::TravelDatesExtractionJob.set(wait: DEBOUNCE_WAIT).perform_later(conversation_id)
    true
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError, ActiveJob::EnqueueError => e
    release_debounce_key(debounce_key) if acquired
    Rails.logger.warn("[PSR::TravelDates] Could not schedule extraction for conversation #{conversation_id} (#{e.class})")
    false
  end

  def self.release_debounce_key(debounce_key)
    Redis::Alfred.delete(debounce_key)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
  end

  private_class_method :eligible_conversation?, :schedule_debounced_job, :release_debounce_key
end
