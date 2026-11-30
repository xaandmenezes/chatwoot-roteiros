class Api::V1::Accounts::CatalogsController < Api::V1::Accounts::BaseController
  include ActiveStorage::Streaming
  include DashboardCookieAuthentication

  # Opening the library PDF in a new tab is a native navigation: the dashboard
  # cookie carries the credentials instead of the axios headers.
  prepend_before_action :read_dashboard_credentials, only: [:download]
  before_action :no_store, only: [:download]
  before_action :fetch_catalog, only: [:show, :update, :archive, :unarchive, :download]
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

  def download
    return head :not_found unless @catalog.file.attached?

    stream_pdf(@catalog.file.blob)
  end

  private

  # Catalog denials are permission failures, not authentication failures.
  def render_unauthorized(message)
    render json: { error: message }, status: :forbidden
  end

  def fetch_catalog
    @catalog = Catalog.find(params[:id])
  end

  def check_authorization
    authorize(@catalog || Catalog)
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

  def stream_pdf(blob)
    send_stream(filename: @catalog.pdf_filename, type: Catalog::PDF_CONTENT_TYPE, disposition: :inline) do |stream|
      blob.download { |chunk| stream.write(chunk) }
    end
  rescue ActiveStorage::FileNotFoundError
    head :not_found
  end
end
