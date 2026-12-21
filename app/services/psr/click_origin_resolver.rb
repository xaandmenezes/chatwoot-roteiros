require 'rack/utils'

class Psr::ClickOriginResolver
  ORGANIC_SOCIAL_MEDIUMS = %w[bio organic social direct stories referral linktree].to_set.freeze
  ORGANIC_SOCIAL_CAMPAIGNS = %w[bio_instagram].to_set.freeze
  CLICK_ID_KEYS = %w[gclid wbraid gbraid gad_source fbclid ttclid].freeze
  ROUTE_DEFAULT_UTMS = {
    'root' => %w[instagram bio].freeze,
    'direct-instagram' => %w[instagram direct].freeze
  }.freeze

  class << self
    def resolve(payload)
      return nil unless payload.is_a?(Hash)

      payload['resolved_origin'].to_s.strip.presence || resolve_from_signals(payload)
    end

    def resolve_first_touch(source: nil, medium: nil, referrer: nil, landing_path: nil, origin_channel: nil)
      landing_params = parse_query_params(landing_path)
      merged_source, merged_medium = merge_first_touch_utm(source, medium, landing_params)

      ad_network = ad_network_from_params(landing_params, source: merged_source, medium: merged_medium)
      return ad_network if ad_network.present?

      resolved = resolve_from_first_touch_fields(merged_source, merged_medium, referrer, landing_params)
      return resolved if resolved.present?

      Psr::AttributionLabels.origin_label_for(source: merged_source, medium: merged_medium, origin_channel: origin_channel)
    end

    def present_click_ids(payload)
      return [] unless payload.is_a?(Hash)

      CLICK_ID_KEYS.select { |key| payload[key].present? }
    end

    private

    def resolve_from_signals(payload)
      route = payload['route'].is_a?(Hash) ? payload['route'] : {}
      resolve_paid_media(payload) ||
        resolve_custom_utms(payload, route) ||
        Psr::ClickReferrerClassifier.classify(payload['referrer'], route: route) ||
        route['name'].to_s.strip.presence ||
        'Link rastreado'
    end

    def merge_first_touch_utm(source, medium, landing_params)
      explicit_source = non_generic_source(source)
      merged_source = explicit_source || landing_params['utm_source'].presence || source.presence
      merged_medium = if explicit_source
                        medium.presence || landing_params['utm_medium'].presence
                      else
                        landing_params['utm_medium'].presence || medium.presence
                      end
      [merged_source, merged_medium]
    end

    def non_generic_source(source)
      cleaned = source.to_s.strip.presence
      return nil if cleaned.blank? || %w[site website].include?(cleaned.downcase)

      cleaned
    end

    def payload_source(payload)
      payload['utm_source'].to_s.strip.presence || payload['source'].to_s.strip
    end

    def payload_medium(payload)
      payload['utm_medium'].to_s.strip.presence || payload['medium'].to_s.strip
    end

    def resolve_from_first_touch_fields(source, medium, referrer, landing_params)
      return nil if source.blank? && referrer.blank?

      candidate = resolve(
        'utm_source' => source,
        'utm_medium' => medium,
        'utm_campaign' => landing_params['utm_campaign'],
        'referrer' => referrer,
        'gclid' => landing_params['gclid'],
        'wbraid' => landing_params['wbraid'],
        'gbraid' => landing_params['gbraid'],
        'gad_source' => landing_params['gad_source'],
        'fbclid' => landing_params['fbclid'],
        'ttclid' => landing_params['ttclid']
      )
      candidate unless candidate == 'Link rastreado'
    end

    def resolve_paid_media(payload)
      norm_source = payload_source(payload).downcase
      norm_medium = payload_medium(payload).downcase.tr('-', '_')
      paid_med = Psr::AttributionLabels.paid_medium?(norm_medium)

      return 'Google Ads' if google_ads_signal?(payload, norm_source, paid_med)
      return 'Meta Ads' if meta_ads_signal?(payload, norm_source, norm_medium, paid_med)
      return 'TikTok Ads' if tiktok_ads_signal?(payload, norm_source, paid_med)

      nil
    end

    def google_ads_signal?(payload, norm_source, paid_med)
      payload['gclid'].present? ||
        payload['wbraid'].present? ||
        payload['gbraid'].present? ||
        payload['gad_source'].present? ||
        (norm_source == 'google' && paid_med) ||
        Psr::ClickReferrerClassifier.google_ads_referrer?(payload['referrer'])
    end

    def meta_ads_signal?(payload, norm_source, norm_medium, paid_med)
      return true if Psr::AttributionLabels::META_SOURCES.include?(norm_source) && paid_med

      payload['fbclid'].present? && !organic_fbclid?(norm_source, norm_medium, payload['utm_campaign'])
    end

    def tiktok_ads_signal?(payload, norm_source, paid_med)
      payload['ttclid'].present? || (norm_source == 'tiktok' && paid_med)
    end

    def organic_fbclid?(norm_source, norm_medium, utm_campaign)
      return false if Psr::AttributionLabels.paid_medium?(norm_medium)

      norm_campaign = utm_campaign.to_s.downcase.strip
      norm_source == 'linktree' ||
        ORGANIC_SOCIAL_MEDIUMS.include?(norm_medium) ||
        ORGANIC_SOCIAL_CAMPAIGNS.include?(norm_campaign)
    end

    def resolve_custom_utms(payload, route)
      utm_source = payload_source(payload)
      return nil if utm_source.blank?

      norm_source = utm_source.downcase
      norm_medium = payload_medium(payload).downcase

      return linktree_label(route) if linktree_utm?(norm_source, norm_medium, route)
      return resolve_direct_instagram(payload, route) if direct_instagram_without_route?(norm_source, norm_medium, route)
      return nil if default_or_generic_utm?(norm_source, norm_medium, route)

      Psr::AttributionLabels::FRIENDLY_SOURCE_MAP[norm_source] || utm_source.first(60)
    end

    def linktree_label(route)
      route['slug'].to_s == 'sitepsr' ? 'Linktree → Site' : 'Linktree'
    end

    def direct_instagram_without_route?(norm_source, norm_medium, route)
      norm_source == 'instagram' && norm_medium == 'direct' && route['slug'].blank?
    end

    def resolve_direct_instagram(payload, route)
      referrer_label = Psr::ClickReferrerClassifier.classify(payload['referrer'], route: route)
      return referrer_label if referrer_label.present? && referrer_label != 'Instagram'

      'Direct Instagram'
    end

    def linktree_utm?(norm_source, norm_medium, route)
      norm_source == 'linktree' || (norm_source == 'instagram' && norm_medium == 'linktree' && route['slug'].to_s == 'sitepsr')
    end

    def default_or_generic_utm?(norm_source, norm_medium, route)
      return true if %w[site website].include?(norm_source)

      ROUTE_DEFAULT_UTMS[route['slug'].to_s] == [norm_source, norm_medium]
    end

    def parse_query_params(raw_path)
      return {} if raw_path.blank? || raw_path.to_s.exclude?('?')

      Rack::Utils.parse_query(raw_path.to_s.split('?', 2).last.to_s)
    rescue StandardError
      {}
    end

    def ad_network_from_params(params, source: nil, medium: nil)
      return 'Google Ads' if %w[gclid wbraid gbraid gad_source].any? { |key| params[key].present? }

      if params['fbclid'].present?
        norm_source = source.to_s.downcase.strip
        norm_medium = medium.to_s.downcase.strip.tr('-', '_')
        return 'Meta Ads' unless organic_fbclid?(norm_source, norm_medium, params['utm_campaign'])
      end
      return 'TikTok Ads' if params['ttclid'].present?

      nil
    end
  end
end
