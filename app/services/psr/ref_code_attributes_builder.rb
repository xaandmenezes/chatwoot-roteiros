class Psr::RefCodeAttributesBuilder
  CLOCK_SKEW_TOLERANCE = 5.minutes

  def self.build(code:, response:, message_at:, extra_evidence: {})
    new(code: code, response: response, message_at: message_at, extra_evidence: extra_evidence).build
  end

  def initialize(code:, response:, message_at:, extra_evidence: {})
    @code = code
    @response = response.is_a?(Hash) ? response : {}
    @message_at = parse_timestamp(message_at)
    @extra_evidence = extra_evidence || {}
  end

  def build
    first_touch = @response['first_touch'].is_a?(Hash) ? @response['first_touch'] : {}
    resolved_origin = Psr::ClickOriginResolver.resolve(@response)

    route_and_utm_attributes(resolved_origin)
      .merge(timing_attributes)
      .merge(first_touch_attributes(first_touch))
      .merge(evidence: build_evidence(resolved_origin, first_touch))
  end

  private

  def route_and_utm_attributes(resolved_origin)
    {
      origin_channel: 'tracked_link',
      origin_label: resolved_origin,
      route_name: @response.dig('route', 'name').presence,
      route_slug: @response.dig('route', 'slug').presence,
      ref_code: @code,
      utm_source: @response['utm_source'].presence,
      utm_medium: @response['utm_medium'].presence,
      utm_campaign: @response['utm_campaign'].presence,
      utm_content: @response['utm_content'].presence,
      passeio: @response['passeio'].presence
    }
  end

  def timing_attributes
    {
      landing_path: @response['landing_path'].presence,
      referrer: @response['referrer'].presence,
      sticky_hit: @response['utm_provenance'].to_s.downcase.include?('sticky'),
      clicked_at: @response['clicked_at'].presence,
      message_at: @message_at
    }
  end

  def first_touch_attributes(first_touch)
    {
      first_touch_source: first_touch['utm_source'].presence,
      first_touch_medium: first_touch['utm_medium'].presence,
      first_touch_campaign: first_touch['utm_campaign'].presence,
      first_touch_referrer: first_touch['referrer'].presence,
      first_touch_landing_path: first_touch['landing_path'].presence,
      first_touch_at: first_touch['at'].presence
    }
  end

  def build_evidence(resolved_origin, first_touch)
    first_touch_origin = @response['first_touch_origin'].to_s.strip.presence ||
                         Psr::ClickOriginResolver.resolve_first_touch(
                           source: first_touch['utm_source'],
                           medium: first_touch['utm_medium'],
                           referrer: first_touch['referrer'],
                           landing_path: first_touch['landing_path']
                         )

    {
      'layer' => 'ref_code',
      'ref_code' => @code,
      'route_id' => @response.dig('route', 'id'),
      'utm_provenance' => @response['utm_provenance'],
      'resolved_origin' => resolved_origin,
      'first_touch_origin' => first_touch_origin,
      'click_ids' => Psr::ClickOriginResolver.present_click_ids(@response).presence,
      'track_psr_checked' => true,
      'ref_code_verified' => true,
      'timing_anomaly' => (timing_anomaly? ? true : nil)
    }.merge(@extra_evidence).compact
  end

  def timing_anomaly?
    clicked_at = parse_timestamp(@response['clicked_at'])
    clicked_at.present? && @message_at.present? && clicked_at > @message_at + CLOCK_SKEW_TOLERANCE
  end

  def parse_timestamp(raw)
    return raw.in_time_zone if raw.respond_to?(:in_time_zone)
    return nil if raw.blank?

    Time.zone.parse(raw.to_s)
  rescue ArgumentError, TypeError
    nil
  end
end
