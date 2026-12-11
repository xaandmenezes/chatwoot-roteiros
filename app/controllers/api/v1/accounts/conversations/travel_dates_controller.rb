class Api::V1::Accounts::Conversations::TravelDatesController < Api::V1::Accounts::Conversations::BaseController
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY

  before_action :ensure_dashboard_user

  def extract
    extraction = Psr::TravelDates::ExtractorService.new(conversation: @conversation).call
    render json: build_extract_response(extraction)
  rescue Psr::Ai::Client::NotConfiguredError
    render json: { error: 'not_configured' }, status: :unprocessable_entity
  rescue Psr::Ai::Client::RequestError => e
    render json: { error: 'request_failed', message: e.message }, status: :bad_gateway
  end

  def apply
    result = Psr::TravelDates::ContactUpdater.new(@conversation.contact).update(
      dates: {
        START_KEY => apply_params[START_KEY],
        END_KEY => apply_params[END_KEY]
      },
      source: 'manual',
      force: true,
      evidence: apply_params[:evidence],
      interests: apply_params[:interests]
    )

    if %i[updated unchanged].include?(result[:status])
      render json: { status: 'applied', applied: result[:applied], custom_attributes: result[:custom_attributes] }
    else
      render json: { error: 'invalid_dates' }, status: :unprocessable_entity
    end
  end

  private

  def ensure_dashboard_user
    head :forbidden unless dashboard_user?
  end

  def apply_params
    @apply_params ||= params.permit(:data_de_chegada, :fim_da_viagem, :evidence, interests: [])
  end

  def build_extract_response(extraction)
    extracted = {
      START_KEY => extraction[:data_de_chegada],
      END_KEY => extraction[:fim_da_viagem]
    }
    existing = Psr::TravelDates::DateNormalizer.contact_dates(@conversation.contact)
    return not_found_payload(extraction, extracted, existing) if extracted.values.all?(&:blank?)
    return auto_apply_or_suggest(extraction, extracted, existing) if extraction[:confidence] == 'high'

    suggestion_payload(extraction, extracted, existing, conflict: conflicting_dates?(extracted, existing))
  end

  def auto_apply_or_suggest(extraction, extracted, existing)
    update_result = Psr::TravelDates::ContactUpdater.new(@conversation.contact).update(
      dates: extracted,
      source: 'ai',
      force: false,
      evidence: extraction[:evidence],
      interests: extraction[:interests]
    )

    if %i[updated unchanged].include?(update_result[:status])
      return applied_payload(extraction, extracted, existing, update_result)
    end

    suggestion_payload(
      extraction,
      extracted,
      update_result[:existing] || existing,
      conflict: true,
      conflicts: update_result[:conflicts]
    )
  end

  def applied_payload(extraction, extracted, existing, update_result)
    {
      status: 'applied',
      conflict: false,
      unchanged: update_result[:status] == :unchanged,
      extracted: extracted,
      applied: update_result[:applied],
      existing: existing,
      confidence: extraction[:confidence],
      evidence: extraction[:evidence],
      interests: extraction[:interests],
      custom_attributes: update_result[:custom_attributes]
    }
  end

  def suggestion_payload(extraction, extracted, existing, conflict:, conflicts: nil)
    {
      status: 'suggestion',
      conflict: conflict,
      conflicts: conflicts,
      extracted: extracted,
      existing: existing,
      confidence: extraction[:confidence],
      evidence: extraction[:evidence],
      interests: extraction[:interests]
    }.compact
  end

  def not_found_payload(extraction, extracted, existing)
    {
      status: 'not_found',
      extracted: extracted,
      existing: existing,
      confidence: extraction[:confidence],
      evidence: extraction[:evidence],
      interests: extraction[:interests]
    }
  end

  def conflicting_dates?(extracted, existing)
    [START_KEY, END_KEY].any? do |key|
      extracted[key].present? && existing[key].present? && extracted[key] != existing[key]
    end
  end
end
