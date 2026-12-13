class Psr::TravelDatesExtractionJob < ApplicationJob
  queue_as :low

  def perform(conversation_id, allow_existing_dates: false)
    conversation = Conversation.includes(:account, :contact, :inbox).find_by(id: conversation_id)
    return unless eligible_for_extraction?(conversation, allow_existing_dates: allow_existing_dates)
    return unless Psr::TravelDates::AutoTriggerService.claim_attempt!(conversation)

    extract_and_apply(conversation, allow_existing_dates: allow_existing_dates)
  rescue Psr::Ai::Client::RequestError => e
    Psr::TravelDates::AutoTriggerService.refund_attempt!(conversation)
    log_extraction_failure(conversation_id, e)
  rescue Psr::Ai::Client::NotConfiguredError => e
    log_extraction_failure(conversation_id, e)
  end

  private

  def eligible_for_extraction?(conversation, allow_existing_dates: false)
    return false unless conversation&.contact
    return false unless Psr::TravelDates::AutoTriggerService.enabled?(conversation.account)
    return false if Psr::MessageEligibility.group_conversation?(conversation)
    return false if existing_dates_block?(conversation.contact, allow_existing_dates: allow_existing_dates)

    Psr::Ai::Settings.new(conversation.account).configured_for?(Psr::TravelDates::ExtractorService::FEATURE)
  end

  def existing_dates_block?(contact, allow_existing_dates:)
    return false if allow_existing_dates
    return false unless Psr::TravelDates::DateNormalizer.dates_present?(contact)

    !Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact)
  end

  def extract_and_apply(conversation, allow_existing_dates:)
    result = Psr::TravelDates::ExtractorService.new(
      conversation: conversation,
      limit: Psr::TravelDates::ExtractorService::AUTO_LIMIT
    ).call
    return unless high_confidence_dates?(result)

    if replacing_past_trip?(conversation.contact, result)
      apply_past_trip_replacement(conversation, result)
    elsif allow_existing_dates
      apply_reschedule(conversation, result)
    else
      apply_standard_extraction(conversation, result)
    end
  end

  def apply_past_trip_replacement(conversation, result)
    update_result = update_contact_dates(conversation.contact, result, force: true, clear_conflicting: true)
    clear_pending_if_applied(conversation, update_result)
  end

  def apply_reschedule(conversation, result)
    update_result = update_contact_dates(conversation.contact, result, override_ai: true, clear_conflicting: true)
    if applied_status?(update_result)
      Psr::TravelDates::PendingSuggestionStore.clear!(conversation)
    elsif suggestable_conflict?(update_result)
      Psr::TravelDates::PendingSuggestionStore.save!(conversation, extraction: result, update_result: update_result)
    end
  end

  def apply_standard_extraction(conversation, result)
    update_result = update_contact_dates(conversation.contact, result)
    clear_pending_if_applied(conversation, update_result)
  end

  def update_contact_dates(contact, result, force: false, override_ai: false, clear_conflicting: false)
    Psr::TravelDates::ContactUpdater.new(contact).update(
      dates: {
        data_de_chegada: result[:data_de_chegada],
        fim_da_viagem: result[:fim_da_viagem]
      },
      source: 'ai',
      force: force,
      override_ai: override_ai,
      clear_conflicting: clear_conflicting,
      evidence: result[:evidence],
      interests: result[:interests]
    )
  end

  def replacing_past_trip?(contact, result)
    Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact) && !extracted_dates_past?(result)
  end

  def extracted_dates_past?(result)
    end_date = Psr::TravelDates::DateNormalizer.parse(result[:fim_da_viagem])
    return end_date < Date.current if end_date

    start_date = Psr::TravelDates::DateNormalizer.parse(result[:data_de_chegada])
    start_date.present? && start_date < Date.current
  end

  def clear_pending_if_applied(conversation, update_result)
    Psr::TravelDates::PendingSuggestionStore.clear!(conversation) if applied_status?(update_result)
  end

  def applied_status?(update_result)
    %i[updated unchanged].include?(update_result[:status])
  end

  def suggestable_conflict?(update_result)
    update_result[:status] == :conflict ||
      (update_result[:status] == :invalid && update_result[:reason] == :incoherent_dates)
  end

  def high_confidence_dates?(result)
    result[:confidence] == 'high' && (result[:data_de_chegada].present? || result[:fim_da_viagem].present?)
  end

  def log_extraction_failure(conversation_id, error)
    Rails.logger.warn("[PSR::TravelDates] Background extraction failed for conversation #{conversation_id}: #{error.class} - #{error.message}")
  end
end
