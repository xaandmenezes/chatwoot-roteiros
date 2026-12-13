class Api::V1::Accounts::Conversations::PsrRecapController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_dashboard_user
  before_action :reject_group_conversation

  def show
    result = Psr::Recap::TriggerService.enqueue_if_eligible!(@conversation)
    render json: Psr::Recap::PayloadBuilder.api_payload(
      @conversation,
      result[:recap],
      settings: settings,
      eligibility: result[:eligibility]
    )
  end

  def refresh
    unless settings.feature_configured_fast?(Psr::Recap::GeneratorService::FEATURE)
      return render json: { error: 'not_configured' }, status: :unprocessable_entity
    end

    result = Psr::Recap::TriggerService.enqueue_manual_refresh!(@conversation)
    payload = Psr::Recap::PayloadBuilder.api_payload(
      @conversation,
      result[:recap],
      settings: settings,
      eligibility: { eligible: true, reason: nil }
    )
    render json: payload, status: :accepted
  end

  private

  def ensure_dashboard_user
    head :forbidden unless dashboard_user?
  end

  def reject_group_conversation
    return unless Psr::MessageEligibility.group_conversation?(@conversation)

    render json: { error: 'group_not_supported' }, status: :unprocessable_entity
  end

  def settings
    @settings ||= Psr::Ai::Settings.new(Current.account)
  end
end
