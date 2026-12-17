class Psr::ConversationRecapJob < ApplicationJob
  queue_as :low

  def perform(conversation_id, force: false)
    conversation = load_conversation(conversation_id)
    return unless conversation

    state = { recap: conversation.psr_conversation_recap, quota_claimed: false, broadcast: false }
    execute_recap(conversation, force: force, state: state)
  rescue Psr::Ai::Client::RequestError => e
    handle_failure(conversation, state, error_code: 'request_failed', error: e)
  rescue Psr::Ai::Client::NotConfiguredError => e
    handle_failure(conversation, state, error_code: 'not_configured', error: e)
  ensure
    finalize_run(conversation_id, conversation, state)
  end

  private

  def load_conversation(conversation_id)
    Conversation.includes(:account, :contact, :inbox, :psr_funnel_stage).find_by(id: conversation_id)
  end

  def execute_recap(conversation, force:, state:)
    mode = resolve_run_mode(conversation, force: force, state: state)
    return unless mode

    state[:recap] ||= Psr::Recap::TriggerService.find_or_create_recap!(conversation)
    result = Psr::Recap::GeneratorService.new(conversation: conversation, recap: state[:recap], mode: mode).call
    persist_result!(state[:recap], result, force: force)
    sync_travel_dates(conversation, result, force: force, state: state)
    sync_tour_interests(conversation, result)
    state[:broadcast] = true
  end

  def resolve_run_mode(conversation, force:, state:)
    return resolve_forced_mode(conversation, state: state) if force

    resolve_auto_mode(conversation, state: state)
  end

  def resolve_forced_mode(conversation, state:)
    return if Psr::MessageEligibility.group_conversation?(conversation)

    settings = Psr::Ai::Settings.new(conversation.account)
    unless settings.feature_configured_fast?(Psr::Recap::GeneratorService::FEATURE)
      mark_failed!(conversation, state, 'not_configured')
      return
    end

    :full
  end

  def resolve_auto_mode(conversation, state:)
    settings = Psr::Ai::Settings.new(conversation.account)
    eligibility = Psr::Recap::EligibilityService.new(conversation, settings: settings, ignore_updating: true).evaluate
    return abort_auto_run(state) unless eligibility[:eligible]

    claimed = Psr::Recap::TriggerService.claim_account_daily_quota!(
      conversation.account,
      limit: settings.recap_daily_account_limit
    )
    return abort_auto_run(state) unless claimed

    state[:quota_claimed] = true
    eligibility[:mode]
  end

  def abort_auto_run(state)
    recap = state[:recap]
    if recap&.updating?
      recap.with_lock { recap.update!(status: 'idle') }
      state[:broadcast] = true
    end
    nil
  end

  def persist_result!(recap, result, force:)
    recap.with_lock do
      attrs = build_update_attributes(recap, result, force: force)
      recap.update!(attrs)
    end
  end

  def build_update_attributes(recap, result, force:)
    attrs = base_update_attributes(recap, result)
    attrs[:summary_text] = result[:summary] unless result[:changed] == false && recap.summary_text.present?
    attrs[:last_message_id] = result[:latest_message_id] if result[:latest_message_id].present?
    attrs.merge!(daily_counter_attributes(recap)) unless force
    attrs
  end

  def base_update_attributes(recap, result)
    {
      status: 'idle',
      last_error: nil,
      generated_at: Time.current,
      provider_id: result[:provider_id] || recap.provider_id,
      model: result[:model] || recap.model,
      incremental_updates_count: result[:mode] == :full ? 0 : recap.incremental_updates_count + 1
    }
  end

  def daily_counter_attributes(recap)
    today = Date.current
    count = recap.daily_updates_date == today ? recap.daily_updates_count + 1 : 1
    { daily_updates_date: today, daily_updates_count: count }
  end

  def sync_travel_dates(conversation, result, force:, state:)
    travel_dates = result[:travel_dates]
    return unless travel_dates.is_a?(Hash) && Psr::TravelDates::AutoTriggerService.enabled?(conversation.account)
    return unless should_sync_travel_dates?(conversation.contact, result, force: force)

    outcome = Psr::TravelDates::AutoApplier.new(conversation, allow_existing_dates: true).apply(travel_dates)
    record_pending_suggestion_state(state, outcome)
  rescue StandardError => e
    Rails.logger.warn("[PSR::Recap] Travel dates sync failed for conversation #{conversation.id}: #{e.class} - #{e.message}")
  end

  def sync_tour_interests(conversation, result)
    raw_interests = result.dig(:travel_dates, :interests)
    return if raw_interests.blank?

    Psr::Interests::TagApplier.new(conversation).apply(raw_interests, replace: false, source: 'ai')
  rescue StandardError => e
    Rails.logger.warn("[PSR::Recap] Tour interests sync failed for conversation #{conversation.id}: #{e.class} - #{e.message}")
  end

  def record_pending_suggestion_state(state, outcome)
    return unless outcome.is_a?(Hash)

    if outcome.key?(:pending_suggestion)
      state[:pending_travel_dates_suggestion] = outcome[:pending_suggestion]
    elsif %i[updated unchanged].include?(outcome[:status])
      state[:pending_travel_dates_suggestion] = nil
    end
  end

  def should_sync_travel_dates?(contact, result, force:)
    return true if force || result[:changed]
    return true unless Psr::TravelDates::DateNormalizer.dates_present?(contact)

    Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact)
  end

  def handle_failure(conversation, state, error_code:, error:)
    Psr::Recap::TriggerService.refund_account_daily_quota!(conversation.account) if state&.dig(:quota_claimed)
    mark_failed!(conversation, state, error_code) if conversation
    Rails.logger.warn("[PSR::Recap] Failed for conversation #{conversation&.id}: #{error.class} - #{error.message}")
  end

  def mark_failed!(conversation, state, error_code)
    recap = state[:recap] || Psr::Recap::TriggerService.find_or_create_recap!(conversation)
    recap.with_lock { recap.update!(status: 'failed', last_error: error_code) }
    state[:recap] = recap
    state[:broadcast] = true
  end

  def finalize_run(conversation_id, conversation, state)
    Psr::Recap::TriggerService.release_inflight!(conversation_id)
    return unless state&.dig(:broadcast) && conversation.present? && state[:recap].present?

    event_data = { conversation: conversation, recap: state[:recap] }
    event_data[:pending_travel_dates_suggestion] = state[:pending_travel_dates_suggestion] if state.key?(:pending_travel_dates_suggestion)

    Rails.configuration.dispatcher.dispatch(Events::Types::PSR_RECAP_UPDATED, Time.zone.now, **event_data)
  end
end
