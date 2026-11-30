require 'net/http'
require 'json'
require 'cgi'

class Psr::TrackClient
  class ConnectionError < StandardError; end

  OPEN_TIMEOUT = 2
  READ_TIMEOUT = 3

  def self.enabled?
    ENV.fetch('TRACK_PSR_API_URL', nil).present? && ENV.fetch('TRACK_PSR_API_TOKEN', nil).present?
  end

  def initialize
    @base_url = ENV.fetch('TRACK_PSR_API_URL', nil).to_s.strip
    @token = ENV.fetch('TRACK_PSR_API_TOKEN', nil).to_s.strip
    @enabled = @base_url.present? && @token.present?
  end

  def enabled?
    @enabled
  end

  def ref_code(code)
    return disabled_response('ref_codes') unless enabled?

    response = request(Net::HTTP::Get, "api/v1/ref_codes/#{CGI.escapeURIComponent(code.to_s)}")
    parse_response(response, 'ref_codes')
  end

  def ad_enrichment(ad_payload, text: nil)
    return disabled_response('ad_enrichment') unless enabled?

    response = request(Net::HTTP::Post, 'api/v1/ad_enrichment', body: { 'ad' => ad_payload, 'text' => text })
    parse_response(response, 'ad_enrichment')
  end

  private

  def disabled_response(endpoint)
    Rails.logger.warn("PSR track_psr client disabled, skipping #{endpoint}")
    nil
  end

  def request(request_class, path, body: nil)
    uri = endpoint(path)
    http_request = request_class.new(uri)
    http_request['Authorization'] = "Bearer #{@token}"
    http_request['Accept'] = 'application/json'

    if body
      http_request['Content-Type'] = 'application/json'
      http_request.body = JSON.generate(body)
    end

    perform(uri, http_request)
  end

  def endpoint(path)
    URI("#{@base_url.delete_suffix('/')}/#{path}")
  end

  def perform(uri, http_request)
    Net::HTTP.start(uri.host, uri.port, nil,
                    use_ssl: uri.scheme == 'https',
                    open_timeout: OPEN_TIMEOUT,
                    read_timeout: READ_TIMEOUT,
                    write_timeout: OPEN_TIMEOUT,
                    max_retries: 0) do |http|
      http.request(http_request)
    end
  rescue Timeout::Error, SocketError, IOError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => e
    raise ConnectionError, "Could not reach track_psr (#{e.class})", cause: nil
  end

  def parse_response(response, endpoint)
    code = response.code.to_i
    raise ConnectionError, "track_psr #{endpoint} returned #{code}" if code == 429 || code >= 500

    unless code.between?(200, 299)
      Rails.logger.warn("PSR track_psr #{endpoint} returned #{code}")
      return nil
    end

    JSON.parse(response.body.to_s, symbolize_names: false)
  rescue JSON::ParserError => e
    Rails.logger.warn("PSR track_psr #{endpoint} returned invalid JSON (#{e.class})")
    nil
  end
end
