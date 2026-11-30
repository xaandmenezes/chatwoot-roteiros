module DashboardCookieAuthentication
  extend ActiveSupport::Concern

  private

  # Native browser navigation (for example opening a PDF in a new tab) sends the
  # dashboard cookie instead of the axios auth headers.
  def read_dashboard_credentials
    raw = cookies['cw_d_session_info']
    return if raw.blank? || explicit_credentials?

    credentials = JSON.parse(raw)
    return unless credentials.is_a?(Hash)

    %w[access-token client uid].each do |key|
      request.headers[key] = credentials[key] if credentials[key].is_a?(String)
    end
  rescue JSON::ParserError
    nil
  end

  def explicit_credentials?
    request.authorization.present? || request.headers['access-token'].present? || authenticate_by_access_token?
  end
end
