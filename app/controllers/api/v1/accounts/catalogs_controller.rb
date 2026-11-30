class Api::V1::Accounts::CatalogsController < Api::V1::Accounts::BaseController
  before_action :fetch_catalog, only: [:show, :update, :archive, :unarchive]
  before_action :check_authorization

  def index
    catalogs = policy_scope(Catalog).search(params[:query])
    @catalogs = filter_by_status(catalogs).ordered.with_attached_file
  end

  def show; end

  def create
    @catalog = Catalog.create!(catalog_params)
  end

  def update
    @catalog.update!(catalog_params)
  end

  def archive
    @catalog.update!(archived_at: @catalog.archived_at || Time.current)
  end

  def unarchive
    @catalog.update!(archived_at: nil)
  end

  private

  def fetch_catalog
    @catalog = Catalog.find(params[:id])
  end

  def check_authorization
    authorize(@catalog || Catalog)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def catalog_params
    params.require(:catalog).permit(:title, :category, :validity_description, :file)
  end

  def filter_by_status(scope)
    case params[:status].presence
    when 'archived' then scope.archived
    when 'all' then scope
    else scope.active
    end
  end
end
