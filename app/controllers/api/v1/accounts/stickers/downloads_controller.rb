class Api::V1::Accounts::Stickers::DownloadsController < Api::V1::Accounts::BaseController
  include ActiveStorage::Streaming
  include DashboardCookieAuthentication

  # Opening the sticker image in a new tab or <img> tag uses the dashboard
  # cookie when explicit axios headers are not attached.
  prepend_before_action :read_dashboard_credentials
  before_action :no_store
  before_action :fetch_sticker
  before_action :check_authorization

  def show
    return head :not_found unless @sticker.file.attached?

    stream_sticker(@sticker.file.blob)
  end

  private

  def fetch_sticker
    @sticker = Current.account.stickers.find(params[:id])
  end

  def check_authorization
    authorize(@sticker, :download?)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def stream_sticker(blob)
    response.headers['Content-Length'] = blob.byte_size.to_s

    send_stream(filename: @sticker.download_filename, type: blob.content_type, disposition: :inline) do |stream|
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
