class V2::Reports::Attribution::Params
  ALLOWED_GROUP_BY = %w[day week month].freeze
  ALLOWED_DATE_MODES = %w[cohort closed_at].freeze
  ALLOWED_ATTRIBUTION_SCOPES = %w[session first_touch].freeze
  ALLOWED_ORIGIN_CHANNELS = %w[meta_ads tracked_link other untracked].freeze
  ALLOWED_VIEWS = %w[origin campaigns first_touch_bridge passeio travel_month].freeze
  ALLOWED_STAGE_ROLES = %w[all open_quote converted].freeze
  EMPTY_FILTER_VALUE = '__none__'.freeze
  DRILLDOWN_FILTER_KEYS = %i[
    origin_label origin_type campaign_label content_label
    first_touch_label bridge_label passeio travel_month
  ].freeze
  LEGACY_SORT_BY = %w[
    conversations_count resolved_count open_count open_quote_count converted_count conversion_rate channel campaign
  ].freeze
  ANALYTICAL_SORT_BY = (LEGACY_SORT_BY + %w[label open_quote_rate]).freeze
  ALLOWED_SORT_BY = ANALYTICAL_SORT_BY
  ALLOWED_SORT_ORDER = %w[desc asc].freeze
  DEFAULT_LOOKBACK_DAYS = 7
  MAX_RANGE_MONTHS = 12
  DEFAULT_PAGE = 1
  DEFAULT_PER_PAGE = 25
  MAX_PER_PAGE = 100

  def initialize(raw_params, timezone:)
    @params = (raw_params || {}).to_h.symbolize_keys
    @timezone = timezone
    validate!
  end

  attr_reader :timezone

  def range
    @range ||= resolve_range
  end

  def previous_range
    @previous_range ||= begin
      duration = (range.end.to_i - range.begin.to_i) + 1
      (range.begin - duration.seconds)...range.begin
    end
  end

  def group_by
    @group_by ||= validate_choice(params[:group_by], ALLOWED_GROUP_BY, 'day', :group_by)
  end

  def date_mode
    @date_mode ||= validate_choice(params[:date_mode], ALLOWED_DATE_MODES, 'cohort', :date_mode)
  end

  def attribution_scope
    @attribution_scope ||= validate_choice(params[:attribution_scope], ALLOWED_ATTRIBUTION_SCOPES, 'session', :attribution_scope)
  end

  def origin_channel
    @origin_channel ||= parse_origin_channel
  end

  def view
    @view ||= parse_view
  end

  def stage_role
    @stage_role ||= validate_choice(params[:stage_role], ALLOWED_STAGE_ROLES, 'all', :stage_role)
  end

  def drilldown_filters
    @drilldown_filters ||= DRILLDOWN_FILTER_KEYS.each_with_object({}) do |key, acc|
      next unless params.key?(key)

      raw = params[key].to_s.strip
      acc[key] = raw == EMPTY_FILTER_VALUE || raw.blank? ? nil : raw
    end
  end

  def sort_by
    allowed = view.present? ? ANALYTICAL_SORT_BY : LEGACY_SORT_BY
    @sort_by ||= validate_choice(params[:sort_by], allowed, 'conversations_count', :sort_by)
  end

  def sort_order
    @sort_order ||= validate_choice(params[:sort_order], ALLOWED_SORT_ORDER, 'desc', :sort_order)
  end

  def inbox_ids
    @inbox_ids ||= parse_inbox_ids
  end

  def assignee_id
    @assignee_id ||= params[:assignee_id].present? ? parse_integer!(params[:assignee_id], :assignee_id) : nil
  end

  def label
    @label ||= params[:label].to_s.strip.presence
  end

  def page
    [params[:page].to_i, DEFAULT_PAGE].max
  end

  def per_page
    requested = params[:per_page].to_i
    requested = DEFAULT_PER_PAGE if requested <= 0
    [requested, MAX_PER_PAGE].min
  end

  private

  attr_reader :params

  def validate!
    range
    group_by
    date_mode
    attribution_scope
    origin_channel
    view
    stage_role
    sort_by
    sort_order
    inbox_ids
    assignee_id
  end

  def resolve_range
    since_raw = params[:since]
    until_raw = params[:until]
    return default_range if since_raw.blank? && until_raw.blank?
    raise ArgumentError, 'Both since and until are required' if since_raw.blank? || until_raw.blank?

    since_time = parse_epoch_time!(since_raw, :since)
    until_time = parse_epoch_time!(until_raw, :until)
    raise ArgumentError, 'since cannot be greater than until' if since_time > until_time
    raise ArgumentError, "Date range cannot exceed #{MAX_RANGE_MONTHS} months" if until_time > since_time + MAX_RANGE_MONTHS.months + 1.day

    since_time..until_time
  end

  def default_range
    now = Time.current.in_time_zone(timezone)
    (now - DEFAULT_LOOKBACK_DAYS.days).beginning_of_day..now.end_of_day
  end

  def parse_epoch_time!(raw, name)
    timestamp = Integer(raw.to_s.strip, 10)
    Time.zone.at(timestamp)
  rescue ArgumentError, TypeError, RangeError
    raise ArgumentError, "Invalid #{name} timestamp"
  end

  def parse_origin_channel
    value = params[:origin_channel].presence
    value.nil? ? nil : validate_choice(value, ALLOWED_ORIGIN_CHANNELS, nil, :origin_channel)
  end

  def parse_view
    value = params[:view].presence
    value.nil? ? nil : validate_choice(value, ALLOWED_VIEWS, nil, :view)
  end

  def parse_inbox_ids
    raw = params[:inbox_ids]
    return [] if raw.blank?

    Array(raw).flat_map { |id| id.to_s.split(',') }.reject(&:blank?).map { |id| parse_integer!(id, :inbox_ids) }
  end

  def validate_choice(raw_value, allowed, default, name)
    value = raw_value.presence || default
    raise ArgumentError, "Invalid #{name}" unless allowed.include?(value.to_s)

    value.to_s
  end

  def parse_integer!(raw, name)
    Integer(raw.to_s.strip, 10)
  rescue ArgumentError, TypeError
    raise ArgumentError, "Invalid #{name}"
  end
end
