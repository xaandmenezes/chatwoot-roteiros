class Api::V1::Accounts::Conversations::CatalogDeliveriesController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_user
  before_action :fetch_catalog

  def create
    @delivery = deliver
  rescue Catalogs::Deliver::Error => e
    render json: { error: e.code, message: I18n.t("catalogs.errors.#{e.code}") }, status: :conflict
  end

  private

  def deliver
    Catalogs::Deliver.new(
      catalog: @catalog,
      conversation: @conversation,
      user: Current.user,
      attempt_key: delivery_params[:attempt_key],
      file_version: delivery_params[:file_version]
    ).perform
  end

  def delivery_params
    params.require(:catalog_delivery).permit(:catalog_id, :attempt_key, :file_version)
  end

  def fetch_catalog
    @catalog = policy_scope(Catalog).find(delivery_params[:catalog_id])
    authorize(@catalog, :show?)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def ensure_user
    return if Current.user.is_a?(User)

    render_unauthorized('You are not authorized to do this action')
  end
end
