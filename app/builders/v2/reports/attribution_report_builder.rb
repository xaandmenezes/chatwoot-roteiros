class V2::Reports::AttributionReportBuilder
  include DateRangeHelper
  include TimezoneHelper

  ATTRIBUTED_CHANNELS = %w[meta_ads tracked_link].freeze
  ROW_FIELDS = %i[channel source medium campaign content].freeze
  ATTRIBUTION_KEYS = {
    'session' => {
      channel: 'session_origin_channel',
      source: 'session_origin_source',
      medium: 'session_origin_medium',
      campaign: 'session_origin_campaign',
      content: 'session_origin_content',
      ad_id: 'session_ad_id',
      ref_code: 'session_ref_code'
    }.freeze,
    'first_touch' => {
      channel: 'lead_origin_channel',
      source: 'lead_origin_source',
      medium: 'lead_origin_medium',
      campaign: 'lead_origin_campaign',
      content: 'lead_origin_content',
      ad_id: 'lead_ad_id',
      ref_code: 'lead_ref_code'
    }.freeze
  }.freeze

  def initialize(account:, user:, params:)
    @account = account
    @user = user
    @params = (params || {}).to_h.symbolize_keys
    @query = V2::Reports::Attribution::Params.new(@params, timezone: timezone)
  end

  def build
    {
      summary: summary_data,
      timeseries: timeseries_data,
      rows: rows_aggregator.paginated_rows,
      meta: rows_aggregator.meta
    }
  end

  def csv_export
    rows_aggregator.to_csv
  end

  private

  attr_reader :account, :user, :params, :query

  def range
    query.range
  end

  def timezone
    @timezone ||= timezone_name_from_params(params[:timezone], params[:timezone_offset]) || 'UTC'
  end

  def scoped_conversations
    @scoped_conversations ||= begin
      scope = Conversations::PermissionFilterService.new(account.conversations, user, account).perform
      scope = exclude_whatsapp_groups(scope.where(conversations: { created_at: range }))
      scope = apply_optional_filters(scope)
      scope = scope.joins(:contact) if query.attribution_scope == 'first_touch'
      apply_channel_filter(scope)
    end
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

    channel_node = attribution_node(:channel)
    if query.origin_channel == 'untracked'
      scope.where(channel_node.eq(nil).or(channel_node.not_in(ATTRIBUTED_CHANNELS)))
    else
      scope.where(channel_node.eq(query.origin_channel))
    end
  end

  def attribution_node(field)
    table = query.attribution_scope == 'first_touch' ? Contact.arel_table : Conversation.arel_table
    key = ATTRIBUTION_KEYS.fetch(query.attribution_scope).fetch(field)
    json_text_node(table, :custom_attributes, key)
  end

  def json_text_node(table, column, key)
    Arel::Nodes::InfixOperation.new('->>', table[column], Arel::Nodes.build_quoted(key))
  end

  def summary_data
    counts = scoped_conversations.group(attribution_node(:channel), Conversation.arel_table[:status]).count
    by_channel = { meta_ads: 0, tracked_link: 0, untracked: 0 }
    status_totals = { open: 0, resolved: 0 }

    counts.each do |(raw_channel, raw_status), count|
      by_channel[normalize_channel_sym(raw_channel)] += count
      status_sym = V2::Reports::Attribution::RowsAggregator::STATUS_MAP[raw_status]
      status_totals[status_sym] += count if status_totals.key?(status_sym)
    end

    build_summary_hash(by_channel, status_totals)
  end

  def build_summary_hash(by_channel, status_totals)
    attributed = by_channel[:meta_ads] + by_channel[:tracked_link]
    total = attributed + by_channel[:untracked]

    {
      total_conversations: total,
      attributed_conversations: attributed,
      untracked_conversations: by_channel[:untracked],
      attribution_rate: total.positive? ? ((attributed.to_f / total) * 100).round(2) : 0.0,
      open_conversations: status_totals[:open],
      resolved_conversations: status_totals[:resolved],
      by_channel: by_channel
    }
  end

  def normalize_channel_sym(raw_channel)
    ATTRIBUTED_CHANNELS.include?(raw_channel) ? raw_channel.to_sym : :untracked
  end

  def timeseries_data
    grouped = scoped_conversations
              .group(attribution_node(:channel))
              .group_by_period(
                query.group_by, 'conversations.created_at',
                range: range, time_zone: timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
              )
              .count

    buckets = empty_timeseries_buckets
    grouped.each do |(raw_channel, bucket_date), count|
      bucket = (buckets[bucket_date] ||= empty_bucket_counts(bucket_date))
      bucket[normalize_channel_sym(raw_channel)] += count
      bucket[:total] += count
    end

    buckets.keys.sort.map { |date| buckets[date] }
  end

  def empty_timeseries_buckets
    bucket_dates = Conversation.none.group_by_period(
      query.group_by, 'conversations.created_at',
      range: range, time_zone: timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
    ).count.keys

    bucket_dates.index_with { |date| empty_bucket_counts(date) }
  end

  def empty_bucket_counts(date)
    {
      timestamp: date.in_time_zone(timezone).to_i,
      meta_ads: 0,
      tracked_link: 0,
      untracked: 0,
      total: 0
    }
  end

  def rows_aggregator
    @rows_aggregator ||= begin
      dimension_nodes = ROW_FIELDS.map { |field| attribution_node(field) }
      grouped_counts = scoped_conversations.group(*dimension_nodes, Conversation.arel_table[:status]).count
      detail_counts = %i[ref_code ad_id].index_with do |field|
        scoped_conversations.group(*dimension_nodes, attribution_node(field)).count
      end
      V2::Reports::Attribution::RowsAggregator.new(
        counts: { rows: grouped_counts, details: detail_counts },
        sort_by: query.sort_by,
        sort_order: query.sort_order,
        page: query.page,
        per_page: query.per_page
      )
    end
  end
end
