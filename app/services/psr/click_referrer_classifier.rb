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

  GOOGLE_DOMAIN_REGEX = /\A(?:[a-z0-9-]+\.)*google\.(?:com|com\.[a-z]{2}|co\.[a-z]{2}|[a-z]{2})\z/
  YAHOO_DOMAIN_REGEX = /\A(?:[a-z0-9-]+\.)*yahoo\.(?:com|com\.[a-z]{2}|co\.[a-z]{2}|[a-z]{2})\z/
  VALID_HOST_REGEX = /\A[a-z0-9-]+(?:\.[a-z0-9-]+)+\z/

  class << self
    def classify(referrer, route: {})
      host = extract_host(referrer)
      return nil if host.blank?
      return 'Blog PSR' if host == 'blog.portoseguroroteiros.com.br'
      return nil if internal_psr_domain?(host)

      clean = host.sub(/\Awww\./, '')
      search_engine_label(clean, host) || social_label(clean, host, route) || (clean if clean.match?(VALID_HOST_REGEX))
    end

    def google_ads_referrer?(referrer)
      host = extract_host(referrer)
      return false if host.blank?

      host == 'doubleclick.net' || host.end_with?('.doubleclick.net') || host.start_with?('googleads.')
    end

    def extract_host(raw_url)
      str = raw_url.to_s.strip
      return nil if str.blank? || str.include?(' ')

      uri = URI.parse(normalize_url_scheme(str))
      host = (uri.host || uri.opaque).to_s.split(':').first&.downcase&.strip.presence
      host if host.present? && host.match?(/\A[a-z0-9.-]+\z/)
    rescue URI::InvalidURIError, StandardError
      nil
    end

    private

    def search_engine_label(clean, host)
      return 'Google Orgânico' if clean.match?(GOOGLE_DOMAIN_REGEX) || host == 'com.google.android.googlequicksearchbox'
      return 'Bing Orgânico' if host_matches?(clean, 'bing.com')
      return 'DuckDuckGo' if host_matches?(clean, 'duckduckgo.com')
      return 'Yahoo' if clean.match?(YAHOO_DOMAIN_REGEX)
      return 'Brave Search' if %w[search.brave.com brave.com].include?(clean)

      nil
    end

    def social_label(clean, host, route)
      sitepsr = route['slug'].to_s == 'sitepsr'
      if host_matches?(clean, 'linktr.ee')
        sitepsr ? 'Linktree → Site' : 'Linktree'
      elsif host_matches?(clean, 'instagram.com') || host == 'com.instagram.android'
        sitepsr ? 'Instagram → Site' : 'Instagram' unless route['slug'].to_s == 'direct-instagram'
      elsif host_matches?(clean, 'facebook.com', 'fb.com') || host == 'com.facebook.katana'
        sitepsr ? 'Facebook → Site' : 'Facebook'
      elsif host_matches?(clean, 'tiktok.com')
        sitepsr ? 'TikTok → Site' : 'TikTok'
      elsif host_matches?(clean, 'l.wl.co', 'whatsapp.com', 'wa.me')
        sitepsr ? 'WhatsApp → Site' : 'WhatsApp'
      end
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
