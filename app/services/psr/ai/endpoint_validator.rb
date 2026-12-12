require 'ipaddr'
require 'ssrf_filter'

class Psr::Ai::EndpointValidator
  class InvalidEndpointError < StandardError; end

  MAX_URL_LENGTH = 500
  ALLOWED_LOCAL_SCHEMES = %w[http https].freeze
  BLOCKED_IPV4_RANGES = %w[
    0.0.0.0/8
    10.0.0.0/8
    100.64.0.0/10
    127.0.0.0/8
    169.254.0.0/16
    172.16.0.0/12
    192.0.0.0/24
    192.0.2.0/24
    192.88.99.0/24
    192.168.0.0/16
    198.18.0.0/15
    198.51.100.0/24
    203.0.113.0/24
    224.0.0.0/4
    240.0.0.0/4
  ].map { |cidr| IPAddr.new(cidr) }.freeze
  BLOCKED_IPV6_RANGES = %w[
    ::/96
    ::/128
    ::1/128
    ::ffff:0:0:0/96
    64:ff9b::/96
    64:ff9b:1::/48
    100::/64
    2001:2::/48
    2001:10::/28
    2001:20::/28
    2001:db8::/32
    fc00::/7
    fe80::/10
    fec0::/10
    ff00::/8
  ].map { |cidr| IPAddr.new(cidr) }.freeze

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
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_required') if @raw_url.blank?
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_too_long') if @raw_url.length > MAX_URL_LENGTH

    uri = parse_uri
    validate_uri_structure!(uri)
    validate_public_addresses!(uri.hostname) if @resolve_dns && !allow_private_network?

    uri.to_s.chomp('/')
  end

  private

  def parse_uri
    URI.parse(@raw_url)
  rescue URI::InvalidURIError
    raise InvalidEndpointError, I18n.t('psr_ai.errors.invalid_base_url')
  end

  def validate_uri_structure!(uri)
    validate_scheme!(uri)
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_host_required') if uri.hostname.blank?
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_credentials_forbidden') if uri.userinfo.present?
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_query_or_fragment_forbidden') if uri.query.present? || uri.fragment.present?
  end

  def validate_scheme!(uri)
    scheme = uri.scheme.to_s.downcase
    return if scheme == 'https'
    return if allow_private_network? && ALLOWED_LOCAL_SCHEMES.include?(scheme)

    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_https_required')
  end

  def validate_public_addresses!(hostname)
    addresses = resolve_addresses(hostname)
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_unresolvable') if addresses.empty?
    return if addresses.none? { |address| unsafe_address?(address) }

    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_private_address')
  end

  def resolve_addresses(hostname)
    SsrfFilter::DEFAULT_RESOLVER.call(hostname)
  rescue Resolv::ResolvError, SocketError, SsrfFilter::Error
    raise InvalidEndpointError, I18n.t('psr_ai.errors.base_url_unresolvable')
  end

  def unsafe_address?(address)
    ip = normalize_ip(address)
    ranges = ip.ipv4? ? BLOCKED_IPV4_RANGES : BLOCKED_IPV6_RANGES
    ranges.any? { |range| range.include?(ip) }
  rescue IPAddr::InvalidAddressError
    true
  end

  def normalize_ip(address)
    ip = address.is_a?(IPAddr) ? address : IPAddr.new(address.to_s)
    ip.ipv4_mapped? ? ip.native : ip
  end

  def allow_private_network?
    Rails.env.development? || SafeFetch.allow_private_network?
  end
end
