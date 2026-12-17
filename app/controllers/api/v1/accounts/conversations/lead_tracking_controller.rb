class Api::V1::Accounts::Conversations::LeadTrackingController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_dashboard_user

  def show
    render json: Psr::LeadTrackingService.new(conversation: @conversation, user: Current.user).call
  end

  private

  def ensure_dashboard_user
    head :forbidden unless dashboard_user?
  end
end
