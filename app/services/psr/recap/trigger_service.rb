class Psr::Recap::TriggerService
  INFLIGHT_KEY_PREFIX = 'PSR_RECAP_INFLIGHT:'.freeze
  INFLIGHT_TTL = 90
  DAILY_ACCOUNT_KEY_PREFIX = 'PSR_RECAP_DAILY_ACCOUNT:'.freeze
  DAILY_ACCOUNT_TTL = 48.hours.to_i
  REDIS_ERRORS = [Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError].freeze

  def self.inflight_key(conversation_id)
    "#{INFLIGHT_KEY_PREFIX}#{conversation_id}"
  end

  def self.daily_account_key(account_id, date = Date.current)
    "#{DAILY_ACCOUNT_KEY_PREFIX}#{account_id}:#{date.iso8601}"
  end

  def self.account_daily_count(account, date = Date.current)
    Redis::Alfred.get(daily_account_key(account.id, date)).to_i
  rescue *REDIS_ERRORS
    0
  end

  def self.claim_account_daily_quota!(account, limit:, date: Date.current)
    key = daily_account_key(account.id, date)
    count = Redis::Alfred.incr(key)
    Redis::Alfred.expire(key, DAILY_ACCOUNT_TTL)
    return true if count <= limit

    decrement_redis_counter(key)
    false
  rescue *REDIS_ERRORS => e
    Rails.logger.warn("[PSR::Recap] Could not claim daily quota for account #{account.id} (#{e.class})")
    false
  end

  def self.refund_account_daily_quota!(account, date: Date.current)
    decrement_redis_counter(daily_account_key(account.id, date))
  rescue *REDIS_ERRORS => e
    Rails.logger.warn("[PSR::Recap] Could not refund daily quota for account #{account.id} (#{e.class})")
    nil
  end

  def self.release_inflight!(conversation_id)
    Redis::Alfred.delete(inflight_key(conversation_id))
  rescue *REDIS_ERRORS
    nil
  end

  def self.find_or_create_recap!(conversation)
    Psr::ConversationRecap.find_or_create_by!(conversation_id: conversation.id) do |record|
      record.account_id = conversation.account_id
    end
  rescue ActiveRecord::RecordNotUnique
    Psr::ConversationRecap.find_by!(conversation_id: conversation.id)
  end

  def self.enqueue_if_eligible!(conversation)
    eligibility = Psr::Recap::EligibilityService.new(conversation).evaluate
    return { enqueued: false, recap: conversation.psr_conversation_recap, eligibility: eligibility } unless eligibility[:eligible]

    enqueue_with_inflight_lock(conversation, force: false, eligibility: eligibility)
  end

  def self.enqueue_manual_refresh!(conversation)
    raise Psr::Ai::Client::NotConfiguredError, 'No AI provider configured for recap' unless recap_configured?(conversation)

    enqueue_with_inflight_lock(conversation, force: true, eligibility: { eligible: true, reason: nil })
  end

  def self.enqueue_with_inflight_lock(conversation, force:, eligibility:)
    acquired = acquire_inflight!(conversation.id)
    return already_updating_result(conversation, force: force) unless acquired

    recap = mark_updating!(conversation)
    Psr::ConversationRecapJob.perform_later(conversation.id, force: force)
    { enqueued: true, recap: recap, eligibility: eligibility }
  rescue *REDIS_ERRORS, ActiveJob::EnqueueError => e
    rollback_failed_enqueue(conversation.id, recap, acquired: acquired)
    Rails.logger.warn("[PSR::Recap] Could not enqueue recap for conversation #{conversation.id} (#{e.class})")
    { enqueued: false, recap: conversation.psr_conversation_recap, eligibility: eligibility }
  end

  def self.already_updating_result(conversation, force:)
    recap = force ? find_or_create_recap!(conversation) : conversation.psr_conversation_recap
    { enqueued: false, recap: recap, eligibility: { eligible: false, reason: :already_updating } }
  end

  def self.acquire_inflight!(conversation_id)
    Redis::Alfred.set(inflight_key(conversation_id), '1', nx: true, ex: INFLIGHT_TTL)
  end

  def self.mark_updating!(conversation)
    recap = find_or_create_recap!(conversation)
    recap.with_lock { recap.update!(status: 'updating', last_error: nil) }
    recap
  end

  def self.rollback_failed_enqueue(conversation_id, recap, acquired:)
    release_inflight!(conversation_id) if acquired
    return unless recap&.updating?

    recap.with_lock { recap.update!(status: 'idle') }
  rescue StandardError
    nil
  end

  def self.recap_configured?(conversation)
    Psr::Ai::Settings.new(conversation.account).feature_configured_fast?(Psr::Recap::GeneratorService::FEATURE)
  end

  def self.decrement_redis_counter(key)
    Redis::Alfred.with do |conn|
      updated = conn.decr(key)
      conn.set(key, 0, ex: DAILY_ACCOUNT_TTL) if updated.negative?
      updated
    end
  end

  private_class_method :enqueue_with_inflight_lock, :already_updating_result, :acquire_inflight!,
                       :mark_updating!, :rollback_failed_enqueue, :recap_configured?, :decrement_redis_counter
end
