class Psr::TravelDatesExtractionJob < ApplicationJob
  queue_as :low

  def perform(conversation_id)
    return unless Psr::TravelDates::AutoTriggerService.enabled?

    conversation = Conversation.includes(:account, :contact, :inbox).find_by(id: conversation_id)
    return unless eligible_for_extraction?(conversation)
    return unless Psr::TravelDates::AutoTriggerService.claim_attempt!(conversation)

    extract_and_apply(conversation)
  rescue Psr::Ai::Client::NotConfiguredError, Psr::Ai::Client::RequestError => e
    Rails.logger.warn("[PSR::TravelDates] Background extraction failed for conversation #{conversation_id}: #{e.class} - #{e.message}")
  end

  private

  def eligible_for_extraction?(conversation)
    return false unless conversation&.contact
    return false if Psr::MessageEligibility.group_conversation?(conversation)
    return false if Psr::TravelDates::DateNormalizer.dates_present?(conversation.contact)

    Psr::Ai::Settings.new(conversation.account).configured_for?(Psr::TravelDates::ExtractorService::FEATURE)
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
end
