class Api::V1::Accounts::Catalogs::DownloadsController < Api::V1::Accounts::BaseController
  include ActiveStorage::Streaming
  include DashboardCookieAuthentication

  # Opening the library PDF in a new tab is a native navigation: the dashboard
  # cookie carries the credentials instead of the axios headers.
  prepend_before_action :read_dashboard_credentials
  before_action :no_store
  before_action :fetch_catalog
  before_action :check_authorization

  def show
    return head :not_found unless @catalog.file.attached?

    stream_pdf(@catalog.file.blob)
  end

  private

  def fetch_catalog
    @catalog = Catalog.find(params[:id])
  end

  def check_authorization
    authorize(@catalog, :download?)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def stream_pdf(blob)
    response.headers['Content-Length'] = blob.byte_size.to_s

    send_stream(filename: @catalog.pdf_filename, type: Catalog::PDF_CONTENT_TYPE, disposition: :inline) do |stream|
      blob.download { |chunk| stream.write(chunk) }
    rescue ActiveStorage::FileNotFoundError
      raise if response.committed?

      response.headers.delete('Content-Length')
      head :not_found
    rescue StandardError
      unless response.committed?
        response.headers.delete('Content-Length')
        head :internal_server_error
      end
      raise
    end
  end
end
