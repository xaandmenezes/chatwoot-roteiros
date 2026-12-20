class V2::Reports::Attribution::ViewNormalizer
  ALLOWED_ORIGIN_TYPES = %w[tracked_link ad text_rule tag unknown].freeze
  EMPTY_FILTER = V2::Reports::Attribution::Params::EMPTY_FILTER_VALUE
  RESOLUTION_TYPE_MAP = {
    'ref_code' => 'tracked_link', 'temporal_window' => 'tracked_link',
    'ad_payload' => 'ad', 'attribution_rule' => 'text_rule', 'tag_map' => 'tag'
  }.freeze
  LEGACY_CHANNEL_TYPE_MAP = { 'meta_ads' => 'ad', 'tracked_link' => 'tracked_link' }.freeze

  def self.origin_type_for(resolution_method:, origin_channel: nil, legacy_channel: nil)
    RESOLUTION_TYPE_MAP[resolution_method.to_s] ||
      LEGACY_CHANNEL_TYPE_MAP[origin_channel.to_s.strip.presence || legacy_channel.to_s.strip.presence] ||
      'unknown'
  end

  def initialize(view:, attribution_scope: 'session')
    @view = view.to_s
    @attribution_scope = attribution_scope.to_s
  end

  def normalize_tuple(raw_tuple)
    values = Array(raw_tuple)
    case view
    when 'origin' then normalize_origin_tuple(values)
    when 'campaigns' then normalize_campaigns_tuple(values)
    when 'first_touch_bridge' then normalize_first_touch_bridge_tuple(values)
    when 'passeio' then { passeio: clean(values[0]) }
    when 'travel_month' then { travel_month: clean(values[0]) }
    end
  end

  def row_descriptor(key)
    case view
    when 'origin' then origin_descriptor(key)
    when 'campaigns' then campaigns_descriptor(key)
    when 'first_touch_bridge' then first_touch_bridge_descriptor(key)
    when 'passeio' then single_field_descriptor(:passeio, key[:passeio])
    when 'travel_month' then single_field_descriptor(:travel_month, key[:travel_month])
    end
  end

  def drilldown_target(filters)
    case view
    when 'origin' then origin_drilldown_target(filters)
    when 'campaigns' then campaigns_drilldown_target(filters)
    when 'first_touch_bridge' then first_touch_bridge_drilldown_target(filters)
    when 'passeio' then single_drilldown_target(filters, :passeio)
    when 'travel_month' then single_drilldown_target(filters, :travel_month)
    end
  end

  private

  attr_reader :view, :attribution_scope

  def clean(value)
    value.to_s.strip.presence
  end

  def normalize_origin_tuple(values)
    resolution_method, label_or_referrer, origin_channel, utm_source, utm_medium, route_name,
      legacy_channel, legacy_source, legacy_medium, resolved_first_touch = values

    resolved_type = self.class.origin_type_for(
      resolution_method: resolution_method, origin_channel: origin_channel, legacy_channel: legacy_channel
    )
    ctx = {
      label: clean(label_or_referrer),
      source: clean(utm_source) || clean(legacy_source),
      medium: clean(utm_medium) || clean(legacy_medium),
      route_name: clean(route_name),
      origin_channel: effective_origin_channel(origin_channel, legacy_channel),
      resolved_first_touch: clean(resolved_first_touch)
    }
    { origin_label: resolve_scoped_origin_label(ctx), origin_type: resolved_type }
  end

  def effective_origin_channel(origin_channel, legacy_channel)
    channels = attribution_scope == 'first_touch' ? [legacy_channel, origin_channel] : [origin_channel, legacy_channel]
    channels.filter_map { |value| clean(value) }.first
  end

  def resolve_scoped_origin_label(ctx)
    if attribution_scope == 'first_touch'
      return ctx[:resolved_first_touch] ||
             clean(Psr::ClickOriginResolver.resolve_first_touch(
                     source: ctx[:source], medium: ctx[:medium], referrer: ctx[:label], origin_channel: ctx[:origin_channel]
                   )) || ctx[:label]
    end

    resolve_origin_label(**ctx.slice(:source, :medium, :route_name, :origin_channel).merge(origin_label: ctx[:label]))
  end

  def normalize_campaigns_tuple(values)
    campaign_label, utm_campaign, legacy_campaign, content_label, ad_title, utm_content, legacy_content = values[0, 7]
    origin = normalize_origin_tuple(values[7..])
    friendly_campaign = clean(Psr::AttributionLabels.friendly_campaign_label(clean(utm_campaign) || clean(legacy_campaign)))
    resolved_campaign = attribution_scope == 'first_touch' ? friendly_campaign : (clean(campaign_label) || friendly_campaign)
    resolved_content = clean(content_label) || clean(ad_title) ||
                       clean(Psr::AttributionLabels.friendly_content_label(clean(utm_content) || clean(legacy_content)))

    origin.merge(campaign_label: resolved_campaign, content_label: resolved_content)
  end

  def normalize_first_touch_bridge_tuple(values)
    first_touch = extract_first_touch_label(values[0, 7])
    bridge = extract_bridge_label(values[7..])

    { first_touch_label: first_touch, bridge_label: bridge }
  end

  def extract_first_touch_label(values)
    ft_source, ft_medium, ft_referrer, lead_source, lead_medium, lead_channel, resolved_first_touch = values
    return clean(resolved_first_touch) if clean(resolved_first_touch)

    clean(Psr::ClickOriginResolver.resolve_first_touch(
            source: clean(ft_source) || clean(lead_source), medium: clean(ft_medium) || clean(lead_medium),
            referrer: clean(ft_referrer), origin_channel: clean(lead_channel)
          )) || clean(ft_referrer)
  end

  def extract_bridge_label(values)
    route_name, route_slug, origin_label, origin_channel, utm_source, utm_medium,
      session_source, session_medium, session_channel = values

    clean(route_name) || clean(route_slug) || resolve_origin_label(
      origin_label: clean(origin_label), source: clean(utm_source) || clean(session_source),
      medium: clean(utm_medium) || clean(session_medium), route_name: clean(route_name),
      origin_channel: clean(origin_channel) || clean(session_channel)
    )
  end

  def resolve_origin_label(origin_label:, source:, medium:, route_name:, origin_channel:)
    origin_label ||
      clean(Psr::AttributionLabels.origin_label_for(
              source: source, medium: medium, route_name: route_name, origin_channel: origin_channel
            ))
  end

  def origin_descriptor(key)
    {
      view: 'origin', label: key[:origin_label], origin_label: key[:origin_label], origin_type: key[:origin_type],
      drilldown: { view: 'origin', origin_label: key[:origin_label] || EMPTY_FILTER, origin_type: key[:origin_type] }
    }
  end

  def campaigns_descriptor(key)
    {
      view: 'campaigns', label: key[:campaign_label], campaign_label: key[:campaign_label],
      content_label: key[:content_label], origin_label: key[:origin_label], origin_type: key[:origin_type],
      drilldown: {
        view: 'campaigns', campaign_label: key[:campaign_label] || EMPTY_FILTER,
        content_label: key[:content_label] || EMPTY_FILTER,
        origin_label: key[:origin_label] || EMPTY_FILTER, origin_type: key[:origin_type]
      }
    }
  end

  def first_touch_bridge_descriptor(key)
    combined = [key[:first_touch_label], key[:bridge_label]].compact.join(' → ').presence
    {
      view: 'first_touch_bridge', label: combined,
      first_touch_label: key[:first_touch_label], bridge_label: key[:bridge_label],
      drilldown: {
        view: 'first_touch_bridge',
        first_touch_label: key[:first_touch_label] || EMPTY_FILTER,
        bridge_label: key[:bridge_label] || EMPTY_FILTER
      }
    }
  end

  def single_field_descriptor(field, value)
    { view: view, label: value, drilldown: { view: view }.merge(field => value || EMPTY_FILTER) }.merge(field => value)
  end

  def origin_drilldown_target(filters)
    require_keys!(filters, %i[origin_label origin_type])
    validate_origin_type!(filters[:origin_type])

    { origin_label: filters[:origin_label], origin_type: filters[:origin_type] }
  end

  def campaigns_drilldown_target(filters)
    require_keys!(filters, %i[campaign_label content_label origin_label origin_type])
    validate_origin_type!(filters[:origin_type])

    filters.slice(:campaign_label, :content_label, :origin_label, :origin_type)
  end

  def first_touch_bridge_drilldown_target(filters)
    require_keys!(filters, %i[first_touch_label bridge_label])
    filters.slice(:first_touch_label, :bridge_label)
  end

  def single_drilldown_target(filters, field)
    require_keys!(filters, [field])
    { field => filters[field] }
  end

  def require_keys!(filters, keys)
    missing = keys.reject { |key| filters.key?(key) }
    raise ArgumentError, "Missing drilldown filters: #{missing.join(', ')}" if missing.any?
  end

  def validate_origin_type!(origin_type)
    raise ArgumentError, 'Invalid origin_type' if ALLOWED_ORIGIN_TYPES.exclude?(origin_type)
  end
end
