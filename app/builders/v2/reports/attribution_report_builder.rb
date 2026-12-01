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
  end

  def build
    {
      summary: summary_data,
      funnel: funnel_metrics.funnel_metadata(date_mode: query.date_mode),
      timeseries: timeseries_data,
      rows: rows_aggregator.paginated_rows,
      meta: rows_aggregator.meta.merge(date_mode: query.date_mode)
    }
  end

  def csv_export
    rows_aggregator.to_csv
  end

  private

  attr_reader :account, :user, :params, :query, :funnel_metrics

  def range
    query.range
  end

  def timezone
    @timezone ||= timezone_name_from_params(params[:timezone], params[:timezone_offset]) || 'UTC'
  end

  def base_conversations
    @base_conversations ||= begin
      scope = Conversations::PermissionFilterService.new(account.conversations, user, account).perform
      scope = exclude_whatsapp_groups(scope)
      scope = scope.left_outer_joins(:psr_conversation_attribution)
      scope = scope.joins(:contact) if query.attribution_scope == 'first_touch'
      scope = apply_optional_filters(scope)
      apply_channel_filter(scope)
    end
  end

  def conversations_for_range(target_range)
    base_conversations.where(conversations: { created_at: target_range })
  end

  def scoped_conversations
    @scoped_conversations ||= conversations_for_range(range)
  end

  def apply_optional_filters(scope)
    scope = scope.where(inbox_id: query.inbox_ids) if query.inbox_ids.present?
    scope = scope.where(assignee_id: query.assignee_id) if query.assignee_id.present?
    scope = apply_label_filter(scope) if query.label.present?
    scope
  end

  def exclude_whatsapp_groups(scope)
    whatsapp_jid = json_text_node(Conversation.arel_table, :additional_attributes, 'whatsapp_jid')
    scope.where.not(whatsapp_jid.not_eq(nil).and(whatsapp_jid.matches('%@g.us')))
  end

  def apply_label_filter(scope)
    conv_ids = ActsAsTaggableOn::Tagging
               .joins(:tag)
               .where(taggable_type: 'Conversation', context: 'labels', tags: { name: query.label })
               .select(:taggable_id)
    contact_ids = ActsAsTaggableOn::Tagging
                  .joins(:tag)
                  .where(taggable_type: 'Contact', context: 'labels', tags: { name: query.label })
                  .select(:taggable_id)
    scope.where(id: conv_ids).or(scope.where(contact_id: contact_ids))
  end

  def apply_channel_filter(scope)
    return scope if query.origin_channel.blank?

    channel_node = attribution_node(:channel, query.attribution_scope)
    if query.origin_channel == 'untracked'
      attr_table = Psr::ConversationAttribution.arel_table
      scope.where(attr_table[:id].eq(nil).and(channel_node.eq(nil).or(channel_node.not_in(ATTRIBUTED_CHANNELS))))
    else
      scope.where(channel_node.eq(query.origin_channel))
    end
  end

  def tracked_scope(scope)
    channel_node = attribution_node(:channel, query.attribution_scope)
    scope.where(Psr::ConversationAttribution.arel_table[:id].not_eq(nil).or(channel_node.in(ATTRIBUTED_CHANNELS)))
  end

  def summary_data
    totals = query.date_mode == 'closed_at' ? cohort_summary_totals(scoped_conversations, query.attribution_scope) : rows_aggregator.summary
    current = period_metrics(range)
    previous = period_metrics(query.previous_range)
    deltas = current.each_with_object({}) do |(key, value), acc|
      acc[key] = funnel_metrics.delta_percentage(value, previous[key])
    end

    build_summary_hash(totals, current, previous, deltas)
  end

  def period_metrics(target_range)
    cohort_scope = conversations_for_range(target_range)
    total_leads = cohort_scope.count
    tracked_leads = tracked_scope(cohort_scope).count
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

  def rows_scope
    @rows_scope ||= if query.date_mode == 'closed_at'
                      ids = funnel_metrics.closed_at_transitions('converted', base_scope: base_conversations, range: range)
                                          .select(:conversation_id).distinct
                      base_conversations.where(id: ids)
                    else
                      scoped_conversations
                    end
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
      funnel: rows_funnel_counts(dims)
    }
  end

  def rows_funnel_counts(dimension_nodes)
    if query.date_mode == 'closed_at'
      { open_quote: {}, converted: rows_scope.group(*dimension_nodes).count }
    else
      {
        open_quote: funnel_metrics.open_quote_scope_for_cohort(rows_scope).group(*dimension_nodes).count,
        converted: funnel_metrics.converted_scope_for_cohort(rows_scope).group(*dimension_nodes).count
      }
    end
  end
end
