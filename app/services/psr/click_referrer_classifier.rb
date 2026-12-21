require 'uri'

class Psr::ClickReferrerClassifier
  INTERNAL_PSR_HOSTS = %w[
    portoseguroroteiros.com.br
    www.portoseguroroteiros.com.br
    teste-psr.portoseguroroteiros.com.br
    whats-psr.portoseguroroteiros.com.br
    track-psr.portoseguroroteiros.com.br
    whatsapp.portoseguroroteiros.com.br
    whatsapp-test.portoseguroroteiros.com.br
    localhost
    127.0.0.1
  ].to_set.freeze

  SOCIAL_RULES = [
    { domains: %w[linktr.ee], label: 'Linktree' },
    { domains: %w[instagram.com], app_host: 'com.instagram.android', label: 'Instagram', skip_route: 'direct-instagram' },
    { domains: %w[facebook.com fb.com], app_host: 'com.facebook.katana', label: 'Facebook' },
    { domains: %w[tiktok.com], label: 'TikTok' },
    { domains: %w[l.wl.co whatsapp.com wa.me], label: 'WhatsApp' }
  ].freeze

  GOOGLE_DOMAIN_REGEX = /\A(?:[a-z0-9-]+\.)*google\.(?:com|com\.[a-z]{2}|co\.[a-z]{2}|[a-z]{2})\z/
  YAHOO_DOMAIN_REGEX = /\A(?:[a-z0-9-]+\.)*yahoo\.(?:com|com\.[a-z]{2}|co\.[a-z]{2}|[a-z]{2})\z/
  VALID_HOST_REGEX = /\A[a-z0-9-]+(?:\.[a-z0-9-]+)+\z/

  class << self
    def classify(referrer, route: {})
      host = extract_host(referrer)
      return nil if host.blank?
      return 'Blog PSR' if host == 'blog.portoseguroroteiros.com.br'
      return nil if internal_psr_domain?(host)

      classify_external_host(host, route)
    end

    def google_ads_referrer?(referrer)
      host = extract_host(referrer)
      return false if host.blank?

      host == 'doubleclick.net' || host.end_with?('.doubleclick.net') || host.start_with?('googleads.')
    end

    def extract_host(raw_url)
      str = raw_url.to_s.strip
      return nil if str.blank? || str.include?(' ')

      parse_host(str)
    rescue StandardError
      nil
    end

    private

    def classify_external_host(host, route)
      clean = host.delete_prefix('www.')
      search_label = search_engine_label(clean, host)
      return search_label if search_label

      social_rule = SOCIAL_RULES.find { |entry| matches_social_rule?(entry, clean, host) }
      return social_label_for(social_rule, route) if social_rule

      clean if clean.match?(VALID_HOST_REGEX)
    end

    def parse_host(str)
      uri = URI.parse(normalize_url_scheme(str))
      raw_host = (uri.host || uri.opaque).to_s.split(':').first
      host = raw_host.to_s.downcase.strip.presence
      host if host.present? && host.match?(/\A[a-z0-9.-]+\z/)
    end

    def search_engine_label(clean, host)
      return 'Google Orgânico' if clean.match?(GOOGLE_DOMAIN_REGEX) || host == 'com.google.android.googlequicksearchbox'
      return 'Bing Orgânico' if host_matches?(clean, 'bing.com')
      return 'DuckDuckGo' if host_matches?(clean, 'duckduckgo.com')
      return 'Yahoo' if clean.match?(YAHOO_DOMAIN_REGEX)
      return 'Brave Search' if %w[search.brave.com brave.com].include?(clean)

      nil
    end

    def social_label_for(rule, route)
      return nil if rule[:skip_route] && route['slug'].to_s == rule[:skip_route]

      route['slug'].to_s == 'sitepsr' ? "#{rule[:label]} → Site" : rule[:label]
    end

    def matches_social_rule?(rule, clean, host)
      host_matches?(clean, *rule[:domains]) || (rule[:app_host].present? && host == rule[:app_host])
    end

    def host_matches?(clean, *domains)
      domains.any? { |domain| clean == domain || clean.end_with?(".#{domain}") }
    end

    def internal_psr_domain?(host)
      return false if host == 'blog.portoseguroroteiros.com.br'

      INTERNAL_PSR_HOSTS.include?(host) || host.end_with?('.portoseguroroteiros.com.br')
    end

    def normalize_url_scheme(str)
      return "https:#{str}" if str.start_with?('//')
      return str if str.match?(%r{\A[a-z][a-z0-9+.-]*://}i)

      "https://#{str}"
    end
  end
end
