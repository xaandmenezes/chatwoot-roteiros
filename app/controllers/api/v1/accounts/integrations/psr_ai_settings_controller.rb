class Api::V1::Accounts::Integrations::PsrAiSettingsController < Api::V1::Accounts::BaseController
  before_action :require_administrator

  rescue_from Psr::Ai::Settings::ValidationError, Psr::Ai::EndpointValidator::InvalidEndpointError,
              ArgumentError, KeyError, ActiveSupport::MessageEncryptor::InvalidMessage do |exception|
    render json: { error: exception.message }, status: :unprocessable_entity
  end

  def show
    render json: settings.public_settings
  end

  def update
    render json: settings.save(settings_params)
  end

  def test_connection
    result = Psr::Ai::ConnectionTester.new(Current.account).call(test_connection_params)
    status = result['ok'] ? :ok : :unprocessable_entity
    render json: result, status: status
  end

  private

  def settings
    @settings ||= Psr::Ai::Settings.new(Current.account)
  end

  def settings_params
    params.permit(
      providers: [:id, :name, :provider_type, :base_url, :default_model, :reasoning_effort, :api_key, :enabled],
      routing: routing_permitted_keys,
      automation: [:auto_travel_dates_enabled, :auto_recap_enabled, :recap_daily_account_limit]
    ).to_h
  end

  def routing_permitted_keys
    Psr::Ai::Settings::FEATURES.index_with do
      [:provider_id, :model, :reasoning_effort, :fallback_provider_id, :fallback_model, :fallback_reasoning_effort]
    end
  end

  def test_connection_params
    params.permit(:id, :name, :provider_type, :base_url, :default_model, :reasoning_effort, :api_key).to_h
  end

  def require_administrator
    return if Current.user.is_a?(User) && !authenticate_by_access_token? && Current.account_user&.administrator?

    head :forbidden
  end
end
