class V2::Reports::AttributionDrilldownBuilder
  include TimezoneHelper

  def initialize(account:, user:, params:)
    @account = account
    @user = user
    @params = (params || {}).to_h.symbolize_keys
    @query = V2::Reports::Attribution::Params.new(@params, timezone: timezone)
    raise ArgumentError, 'view is required' if @query.view.blank?

    @funnel_metrics = V2::Reports::Attribution::FunnelMetrics.new(account: account)
    @scope_builder = V2::Reports::Attribution::ScopeBuilder.new(
      account: account, user: user, query: @query, funnel_metrics: @funnel_metrics
    )
    @view_definition = V2::Reports::Attribution::ViewDefinition.new(
      account: account, view: @query.view, attribution_scope: @query.attribution_scope
    )
    @target = @view_definition.drilldown_target(@query.drilldown_filters)
  end

  def build
    records = paginated_conversations.to_a
    serializer = V2::Reports::DrilldownRecordSerializer.new(account, 'conversations_count', false, records)

    {
      meta: meta,
      payload: records.map { |conversation| serialize_record(serializer, conversation) }
    }
  end

  private

  attr_reader :account, :user, :params, :query, :funnel_metrics, :scope_builder, :view_definition, :target

  def timezone
    @timezone ||= timezone_name_from_params(params[:timezone], params[:timezone_offset]) || 'UTC'
  end

  def meta
    {
      view: query.view,
      stage_role: query.stage_role,
      date_mode: query.date_mode,
      current_page: query.page,
      per_page: query.per_page,
      total_count: paginated_conversations.total_count,
      conversation_count: paginated_conversations.total_count
    }
  end

  def paginated_conversations
    @paginated_conversations ||= filtered_scope
                                 .includes(:assignee, :contact, :inbox, :psr_conversation_attribution)
                                 .reorder(created_at: :desc, id: :desc)
                                 .page(query.page)
                                 .per(query.per_page)
  end

  def filtered_scope
    stage_scoped = apply_stage_role_filter(scope_builder.rows_scope)
    view_definition.filter_scope(stage_scoped, target)
  end

  def apply_stage_role_filter(scope)
    case query.stage_role
    when 'open_quote'
      query.date_mode == 'closed_at' ? scope.none : funnel_metrics.open_quote_scope_for_cohort(scope)
    when 'converted'
      query.date_mode == 'closed_at' ? scope : funnel_metrics.converted_scope_for_cohort(scope)
    else
      scope
    end
  end

  def serialize_record(serializer, conversation)
    serializer.serialize(conversation).merge(attribution: attribution_metadata(conversation))
  end

  def attribution_metadata(conversation)
    attribution = conversation.psr_conversation_attribution
    legacy = scoped_legacy_attributes(conversation)
    origin_type = V2::Reports::Attribution::ViewDefinition.origin_type_for(
      resolution_method: attribution&.resolution_method,
      origin_channel: attribution&.origin_channel,
      legacy_channel: legacy[:channel]
    )

    {
      origin_label: scoped_origin_label(attribution, legacy),
      origin_type: origin_type,
      campaign_label: scoped_campaign_label(attribution, legacy),
      content_label: attribution&.content_label.presence || attribution&.ad_title.presence,
      passeio: attribution&.passeio,
      travel_month: attribution&.travel_month,
      resolution_method: attribution&.resolution_method,
      confidence: attribution&.confidence
    }
  end

  def scoped_legacy_attributes(conversation)
    raw = query.attribution_scope == 'first_touch' ? conversation.contact&.custom_attributes : conversation.custom_attributes
    prefix = query.attribution_scope == 'first_touch' ? 'lead_origin_' : 'session_origin_'
    raw ||= {}
    {
      channel: raw["#{prefix}channel"],
      source: raw["#{prefix}source"],
      medium: raw["#{prefix}medium"],
      campaign: raw["#{prefix}campaign"]
    }
  end

  def scoped_origin_label(attribution, legacy)
    return first_touch_origin_label(attribution, legacy) if query.attribution_scope == 'first_touch'

    attribution&.origin_label.presence || Psr::AttributionLabels.origin_label_for(
      source: legacy[:source], medium: legacy[:medium], origin_channel: legacy[:channel]
    )
  end

  def first_touch_origin_label(attribution, legacy)
    return legacy_origin_label(legacy) unless attribution

    evidence_origin = attribution.evidence&.[]('first_touch_origin').to_s.strip.presence
    evidence_origin || resolve_first_touch_from_attribution(attribution, legacy)
  end

  def legacy_origin_label(legacy)
    Psr::AttributionLabels.origin_label_for(
      source: legacy[:source], medium: legacy[:medium], origin_channel: legacy[:channel]
    )
  end

  def resolve_first_touch_from_attribution(attribution, legacy)
    Psr::ClickOriginResolver.resolve_first_touch(
      source: attribution.first_touch_source.presence || legacy[:source],
      medium: attribution.first_touch_medium.presence || legacy[:medium],
      referrer: attribution.first_touch_referrer,
      landing_path: attribution.first_touch_landing_path,
      origin_channel: legacy[:channel] || attribution.origin_channel
    ) || attribution.first_touch_referrer.presence
  end

  def scoped_campaign_label(attribution, legacy)
    if query.attribution_scope == 'first_touch'
      return Psr::AttributionLabels.friendly_campaign_label(attribution&.first_touch_campaign.presence || legacy[:campaign])
    end

    attribution&.campaign_label.presence || Psr::AttributionLabels.friendly_campaign_label(legacy[:campaign])
  end
end
