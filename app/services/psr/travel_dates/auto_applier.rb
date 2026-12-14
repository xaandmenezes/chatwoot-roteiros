class Psr::TravelDates::AutoApplier
  def initialize(conversation, allow_existing_dates: false)
    @conversation = conversation
    @contact = conversation&.contact
    @allow_existing_dates = allow_existing_dates
  end

  def apply(result)
    return { status: :skipped } unless eligible_result?(result)
    return save_medium_suggestion(result) if result[:confidence] == 'medium'
    return { status: :skipped } unless result[:confidence] == 'high'
    return apply_past_trip_replacement(result) if replacing_past_trip?(result)
    return apply_reschedule(result) if @allow_existing_dates

    apply_standard_extraction(result)
  end

  private

  def eligible_result?(result)
    return false unless @contact
    return false if Psr::MessageEligibility.group_conversation?(@conversation)

    extracted_dates_present?(result)
  end

  def save_medium_suggestion(result)
    return { status: :skipped } if any_existing_future_date? || extracted_dates_past?(result)

    pending = Psr::TravelDates::PendingSuggestionStore.save!(
      @conversation,
      extraction: result,
      update_result: {},
      source: Psr::TravelDates::PendingSuggestionStore::AUTO_SUGGESTION_SOURCE,
      conflict: false
    )
    { status: :suggested, pending_suggestion: pending }
  end

  def apply_past_trip_replacement(result)
    update_result = update_contact_dates(result, force: true, clear_conflicting: true)
    clear_pending_if_applied(update_result)
    update_result
  end

  def apply_reschedule(result)
    return { status: :skipped } if existing_future_dates? && extracted_dates_past?(result)

    update_result = update_contact_dates(result, override_ai: true, clear_conflicting: true)
    if applied_status?(update_result)
      Psr::TravelDates::PendingSuggestionStore.clear!(@conversation)
    elsif suggestable_conflict?(update_result)
      pending = Psr::TravelDates::PendingSuggestionStore.save!(@conversation, extraction: result, update_result: update_result)
      return update_result.merge(pending_suggestion: pending)
    end
    update_result
  end

  def apply_standard_extraction(result)
    update_result = update_contact_dates(result)
    clear_pending_if_applied(update_result)
    update_result
  end

  def update_contact_dates(result, force: false, override_ai: false, clear_conflicting: false)
    Psr::TravelDates::ContactUpdater.new(@contact).update(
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

  def replacing_past_trip?(result)
    Psr::TravelDates::AutoTriggerService.past_trip_dates?(@contact) && !extracted_dates_past?(result)
  end

  def any_existing_future_date?
    Psr::TravelDates::DateNormalizer.contact_dates(@contact).values.any?(&:present?) &&
      !Psr::TravelDates::AutoTriggerService.past_trip_dates?(@contact)
  end

  def existing_future_dates?
    Psr::TravelDates::DateNormalizer.dates_present?(@contact) &&
      !Psr::TravelDates::AutoTriggerService.past_trip_dates?(@contact)
  end

  def extracted_dates_past?(result)
    end_date = Psr::TravelDates::DateNormalizer.parse(result[:fim_da_viagem])
    return end_date < Date.current if end_date

    start_date = Psr::TravelDates::DateNormalizer.parse(result[:data_de_chegada])
    start_date.present? && start_date < Date.current
  end

  def clear_pending_if_applied(update_result)
    Psr::TravelDates::PendingSuggestionStore.clear!(@conversation) if applied_status?(update_result)
  end

  def applied_status?(update_result)
    %i[updated unchanged].include?(update_result[:status])
  end

  def suggestable_conflict?(update_result)
    update_result[:status] == :conflict ||
      (update_result[:status] == :invalid && update_result[:reason] == :incoherent_dates)
  end

  def extracted_dates_present?(result)
    result.is_a?(Hash) && (result[:data_de_chegada].present? || result[:fim_da_viagem].present?)
  end
end
