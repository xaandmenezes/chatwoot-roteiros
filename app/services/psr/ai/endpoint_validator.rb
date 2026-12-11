require 'ssrf_filter'

class Psr::Ai::EndpointValidator
  class InvalidEndpointError < StandardError; end

  MAX_URL_LENGTH = 500
  ALLOWED_LOCAL_SCHEMES = %w[http https].freeze

  def self.validate!(raw_url, resolve_dns: true)
    new(raw_url, resolve_dns: resolve_dns).validate!
  end

  def self.same_origin?(url_a, url_b)
    origin_a = origin_tuple(url_a)
    origin_b = origin_tuple(url_b)
    origin_a.present? && origin_a == origin_b
  end

  def self.origin_tuple(raw_url)
    return if raw_url.blank?

    uri = URI.parse(raw_url.to_s.strip)
    [uri.scheme.to_s.downcase, uri.host.to_s.downcase, uri.port]
  rescue URI::InvalidURIError
    nil
  end
  private_class_method :origin_tuple

  def initialize(raw_url, resolve_dns: true)
    @raw_url = raw_url.to_s.strip
    @resolve_dns = resolve_dns
  end

  def validate!
    raise InvalidEndpointError, 'Base URL is required' if @raw_url.blank?
    raise InvalidEndpointError, 'Base URL is too long' if @raw_url.length > MAX_URL_LENGTH

    uri = parse_uri
    validate_uri_structure!(uri)
    validate_public_addresses!(uri.hostname) if @resolve_dns && !allow_private_network?

    uri.to_s.chomp('/')
  end

  private

  def parse_uri
    URI.parse(@raw_url)
  rescue URI::InvalidURIError
    raise InvalidEndpointError, 'Invalid base URL format'
  end

  def validate_uri_structure!(uri)
    validate_scheme!(uri)
    raise InvalidEndpointError, 'Base URL host is required' if uri.hostname.blank?
    raise InvalidEndpointError, 'Base URL must not include credentials' if uri.userinfo.present?
    raise InvalidEndpointError, 'Base URL must not include query or fragment' if uri.query.present? || uri.fragment.present?
  end

  def validate_scheme!(uri)
    scheme = uri.scheme.to_s.downcase
    return if scheme == 'https'
    return if allow_private_network? && ALLOWED_LOCAL_SCHEMES.include?(scheme)

    raise InvalidEndpointError, 'Base URL must use HTTPS'
  end

  def validate_public_addresses!(hostname)
    addresses = resolve_addresses(hostname)
    raise InvalidEndpointError, 'Base URL host could not be resolved' if addresses.empty?
    return if addresses.none? { |address| unsafe_address?(address) }

    raise InvalidEndpointError, 'Base URL resolves to a private or blocked address'
  end

  def resolve_addresses(hostname)
    SsrfFilter::DEFAULT_RESOLVER.call(hostname)
  rescue Resolv::ResolvError, SocketError, SsrfFilter::Error
    raise InvalidEndpointError, 'Base URL host could not be resolved'
  end

  def unsafe_address?(address)
    SsrfFilter.send(:unsafe_ip_address?, address)
  end

  def allow_private_network?
    Rails.env.development? || SafeFetch.allow_private_network?
  end
end
