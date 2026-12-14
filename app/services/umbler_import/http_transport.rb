require 'net/http'

class UmblerImport::HttpTransport
  DEFAULT_MAX_ATTEMPTS = 3
  DEFAULT_RETRY_BASE_DELAY = 0.5
  MAX_RETRY_DELAY_SECONDS = 60.0

  def initialize(token:, timeouts: {}, request_interval_ms: 0, retry_options: {}, sleeper: nil)
    @token = token
    @open_timeout = timeouts.fetch(:open, 5)
    @read_timeout = timeouts.fetch(:read, 15)
    @write_timeout = timeouts.fetch(:write, 5)
    @request_interval_seconds = normalize_interval(request_interval_ms)
    @max_attempts = [retry_options.fetch(:max_attempts, DEFAULT_MAX_ATTEMPTS).to_i, 1].max
    @retry_base_delay = retry_options.fetch(:base_delay, DEFAULT_RETRY_BASE_DELAY).to_f
    @sleeper = sleeper || Kernel.method(:sleep)
    @last_request_at = nil
  end

  def get(uri)
    attempt = 0
    begin
      attempt += 1
      throttle_request!
      perform_once(uri)
    rescue UmblerImport::Client::TransientError => e
      raise if attempt >= @max_attempts

      @sleeper.call(backoff_delay(attempt, e.retry_after))
      retry
    end
  end

  private

  def normalize_interval(interval_ms)
    value = interval_ms.to_f
    raise ArgumentError, 'request_interval_ms must be non-negative' if value.negative? || !value.finite?

    value / 1000.0
  end

  def throttle_request!
    return unless @request_interval_seconds.positive?

    now = Time.now.to_f
    if @last_request_at
      elapsed = [now - @last_request_at, 0.0].max
      remaining = [@request_interval_seconds - elapsed, @request_interval_seconds].min
      @sleeper.call(remaining) if remaining.positive?
    end
    @last_request_at = Time.now.to_f
  end

  def perform_once(uri)
    request = Net::HTTP::Get.new(uri)
    request['Authorization'] = "Bearer #{@token}"
    request['Accept'] = 'application/json'

    response = send_request(uri, request)
    handle_response!(response)
  end

  def handle_response!(response)
    return response if response.is_a?(Net::HTTPOK)
    raise UmblerImport::Client::NotFoundError, "Umbler resource not found (HTTP #{response.code})" if response.is_a?(Net::HTTPNotFound)

    if response.is_a?(Net::HTTPTooManyRequests)
      raise UmblerImport::Client::RateLimitError.new(
        "Umbler rate limited (HTTP #{response.code})",
        retry_after: parse_retry_after(response['Retry-After'])
      )
    end
    if response.is_a?(Net::HTTPServerError)
      raise UmblerImport::Client::TransientError.new(
        "Umbler request failed (HTTP #{response.code})",
        retry_after: parse_retry_after(response['Retry-After'])
      )
    end

    raise UmblerImport::Client::Error, "Umbler request failed (HTTP #{response.code})"
  end

  def send_request(uri, request)
    Net::HTTP.start(
      uri.host,
      uri.port,
      nil,
      use_ssl: true,
      open_timeout: @open_timeout,
      read_timeout: @read_timeout,
      write_timeout: @write_timeout,
      max_retries: 0
    ) { |http| http.request(request) }
  rescue Timeout::Error, SocketError, IOError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse
    raise UmblerImport::Client::TransientError, 'Could not reach Umbler', cause: nil
  end

  def backoff_delay(attempt, retry_after)
    exponential = @retry_base_delay * (2**(attempt - 1))
    [exponential, retry_after].compact.max.clamp(0.0, MAX_RETRY_DELAY_SECONDS)
  end

  def parse_retry_after(raw)
    return if raw.blank?

    seconds = Float(raw.to_s.strip)
    seconds if seconds.positive? && seconds.finite?
  rescue ArgumentError, TypeError
    nil
  end
end
