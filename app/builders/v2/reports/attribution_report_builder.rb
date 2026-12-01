class V2::Reports::AttributionReportBuilder
  include DateRangeHelper
  include TimezoneHelper
  include V2::Reports::Attribution::FieldNodes

  ROW_FIELDS = %i[channel source medium campaign content].freeze

  def initialize(account:, user:, params:)
    @account = account
    @user = user
    @params = (params || {}).to_h.symbolize_keys
    @query = V2::Reports::Attribution::Params.new(@params, timezone: timezone)
    @funnel_metrics = V2::Reports::Attribution::FunnelMetrics.new(account: account)
    @scope_builder = V2::Reports::Attribution::ScopeBuilder.new(
      account: account, user: user, query: @query, funnel_metrics: @funnel_metrics
    )
  end

  def build
    meta = active_aggregator.meta.merge(date_mode: query.date_mode)
    meta[:view] = query.view if query.view.present?

    {
      summary: summary_data,
      funnel: funnel_metrics.funnel_metadata(date_mode: query.date_mode),
      timeseries: timeseries_data,
      rows: active_aggregator.paginated_rows,
      meta: meta
    }
  end

  def csv_export
    query.view.present? ? view_aggregator.to_csv(view: query.view) : rows_aggregator.to_csv
  end

  private

  attr_reader :account, :user, :params, :query, :funnel_metrics, :scope_builder

  def range
    query.range
  end

  def timezone
    @timezone ||= timezone_name_from_params(params[:timezone], params[:timezone_offset]) || 'UTC'
  end

  def base_conversations
    scope_builder.base_conversations
  end

  def scoped_conversations
    scope_builder.scoped_conversations
  end

  def rows_scope
    scope_builder.rows_scope
  end

  def summary_data
    totals = if query.view.present? || query.date_mode == 'closed_at'
               cohort_summary_totals(scoped_conversations, query.attribution_scope)
             else
               rows_aggregator.summary
             end
    current = period_metrics(range)
    previous = period_metrics(query.previous_range)
    deltas = current.each_with_object({}) do |(key, value), acc|
      acc[key] = funnel_metrics.delta_percentage(value, previous[key])
    end

    build_summary_hash(totals, current, previous, deltas)
  end

  def period_metrics(target_range)
    cohort_scope = scope_builder.conversations_for_range(target_range)
    total_leads = cohort_scope.count
    tracked_leads = scope_builder.tracked_scope(cohort_scope).count
    open_quote_count, converted_count = funnel_metrics.counts_for_period(
      date_mode: query.date_mode, cohort_scope: cohort_scope, base_scope: base_conversations, range: target_range
    )

    {
      total_leads: total_leads,
      tracked_leads: tracked_leads,
      tracking_rate: funnel_metrics.conversion_rate(tracked_leads, total_leads),
      open_quote_count: open_quote_count,
      converted_count: converted_count,
      conversion_rate: funnel_metrics.conversion_rate(converted_count, total_leads)
    }
  end

  def build_summary_hash(totals, current, previous, deltas)
    {
      total_conversations: current[:total_leads], attributed_conversations: current[:tracked_leads],
      untracked_conversations: current[:total_leads] - current[:tracked_leads],
      attribution_rate: current[:tracking_rate],
      open_conversations: totals[:status_totals][:open], resolved_conversations: totals[:status_totals][:resolved],
      by_channel: totals[:by_channel],
      **current, previous: previous, deltas: deltas
    }
  end

  def timeseries_data
    V2::Reports::Attribution::TimeseriesBuilder.new(
      query: query,
      funnel_metrics: funnel_metrics,
      base_conversations: base_conversations,
      scoped_conversations: scoped_conversations
    ).build
  end

  def active_aggregator
    query.view.present? ? view_aggregator : rows_aggregator
  end

  def view_definition
    @view_definition ||= V2::Reports::Attribution::ViewDefinition.new(
      account: account,
      view: query.view,
      attribution_scope: query.attribution_scope
    )
  end

  def view_aggregator
    @view_aggregator ||= V2::Reports::Attribution::ViewAggregator.new(
      view_definition: view_definition,
      counts: view_counts,
      query: query
    )
  end

  def view_counts
    prepared_scope = view_definition.prepare_scope(rows_scope)
    dims = view_definition.dimension_nodes
    {
      rows: prepared_scope.group(*dims, Conversation.arel_table[:status]).count,
      funnel: funnel_counts_for_scope(prepared_scope, dims)
    }
  end

  def rows_aggregator
    @rows_aggregator ||= V2::Reports::Attribution::RowsAggregator.new(
      counts: rows_counts,
      sort_by: query.sort_by,
      sort_order: query.sort_order,
      page: query.page,
      per_page: query.per_page
    )
  end

  def rows_counts
    dims = ROW_FIELDS.map { |field| attribution_node(field, query.attribution_scope) }
    details = %i[ref_code ad_id].index_with do |field|
      node = attribution_node(field, query.attribution_scope)
      rows_scope.where(node.not_eq(nil)).group(*dims, node).count
    end
    {
      rows: rows_scope.group(*dims, Conversation.arel_table[:status]).count,
      details: details,
      funnel: funnel_counts_for_scope(rows_scope, dims)
    }
  end

  def funnel_counts_for_scope(target_scope, dimension_nodes)
    if query.date_mode == 'closed_at'
      { open_quote: {}, converted: target_scope.group(*dimension_nodes).count }
    else
      {
        open_quote: funnel_metrics.open_quote_scope_for_cohort(target_scope).group(*dimension_nodes).count,
        converted: funnel_metrics.converted_scope_for_cohort(target_scope).group(*dimension_nodes).count
      }
    end
  end
end
