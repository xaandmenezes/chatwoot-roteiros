class Psr::TravelDatesExtractionJob < ApplicationJob
  queue_as :low

  def perform(conversation_id, allow_existing_dates: false)
    return unless Psr::TravelDates::AutoTriggerService.enabled?

    conversation = Conversation.includes(:account, :contact, :inbox).find_by(id: conversation_id)
    return unless eligible_for_extraction?(conversation, allow_existing_dates: allow_existing_dates)
    return unless Psr::TravelDates::AutoTriggerService.claim_attempt!(conversation)

    extract_and_apply(conversation)
  rescue Psr::Ai::Client::RequestError => e
    Psr::TravelDates::AutoTriggerService.refund_attempt!(conversation)
    log_extraction_failure(conversation_id, e)
  rescue Psr::Ai::Client::NotConfiguredError => e
    log_extraction_failure(conversation_id, e)
  end

  private

  def eligible_for_extraction?(conversation, allow_existing_dates: false)
    return false unless conversation&.contact
    return false if Psr::MessageEligibility.group_conversation?(conversation)
    return false if existing_dates_block?(conversation.contact, allow_existing_dates: allow_existing_dates)

    Psr::Ai::Settings.new(conversation.account).configured_for?(Psr::TravelDates::ExtractorService::FEATURE)
  end

  def existing_dates_block?(contact, allow_existing_dates:)
    return false if allow_existing_dates
    return false unless Psr::TravelDates::DateNormalizer.dates_present?(contact)

    !Psr::TravelDates::AutoTriggerService.past_trip_dates?(contact)
  end

  def extract_and_apply(conversation)
    result = Psr::TravelDates::ExtractorService.new(
      conversation: conversation,
      limit: Psr::TravelDates::ExtractorService::AUTO_LIMIT
    ).call
    return unless high_confidence_dates?(result)

    Psr::TravelDates::ContactUpdater.new(conversation.contact).update(
      dates: {
        data_de_chegada: result[:data_de_chegada],
        fim_da_viagem: result[:fim_da_viagem]
      },
      source: 'ai',
      force: false,
      evidence: result[:evidence],
      interests: result[:interests]
    )
  end

  def high_confidence_dates?(result)
    result[:confidence] == 'high' && (result[:data_de_chegada].present? || result[:fim_da_viagem].present?)
  end

  def log_extraction_failure(conversation_id, error)
    Rails.logger.warn("[PSR::TravelDates] Background extraction failed for conversation #{conversation_id}: #{error.class} - #{error.message}")
  end
end
