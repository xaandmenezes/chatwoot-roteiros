class Api::V1::Accounts::Psr::CommercialKanbanController < Api::V1::Accounts::BaseController
  before_action :ensure_dashboard_user

  def index
    Psr::CommercialSetupService.ensure_for_account!(Current.account)
    payload = Psr::CommercialKanbanQuery.new(account: Current.account, user: Current.user).call(filter_params)
    response.headers['Cache-Control'] = 'no-store'
    render json: payload
  end

  private

  def ensure_dashboard_user
    return if Current.user.is_a?(User) && Current.account_user.present?

    head :forbidden
  end

  def filter_params
    params.permit(:status, :temperature, :assignee_id, :inbox_id, :team_id, :q)
  end
end
