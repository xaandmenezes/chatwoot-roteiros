class V2::Reports::Attribution::TimeseriesBuilder
  include V2::Reports::Attribution::FieldNodes

  def initialize(query:, funnel_metrics:, base_conversations:, scoped_conversations:)
    @query = query
    @funnel_metrics = funnel_metrics
    @base_conversations = base_conversations
    @scoped_conversations = scoped_conversations
  end

  def build
    query.date_mode == 'closed_at' ? closed_at_timeseries : cohort_timeseries
  end

  private

  attr_reader :query, :funnel_metrics, :base_conversations, :scoped_conversations

  def cohort_timeseries
    buckets = empty_buckets
    populate_channel_buckets(buckets, cohort_channel_counts)
    converted_counts = group_cohort(funnel_metrics.converted_scope_for_cohort(scoped_conversations))
    open_quote_counts = group_cohort(funnel_metrics.open_quote_scope_for_cohort(scoped_conversations))

    buckets.keys.sort.map do |date|
      enrich_cohort_bucket(buckets[date], converted_counts[date] || 0, open_quote_counts[date] || 0)
    end
  end

  def enrich_cohort_bucket(bucket, converted, open_quote)
    leads = bucket[:total]
    bucket.merge(
      leads: leads,
      converted: converted,
      open_quote: open_quote,
      other_leads: [leads - converted - open_quote, 0].max
    )
  end

  def closed_at_timeseries
    buckets = empty_buckets
    populate_channel_buckets(buckets, closed_at_channel_counts)
    open_transitions = funnel_metrics.closed_at_open_quote_transitions(base_scope: base_conversations, range: query.range)
    open_quote_counts = group_transitions(
      funnel_metrics.earliest_transitions(open_transitions, role: 'open_quote', range: query.range)
    )

    buckets.keys.sort.map do |date|
      bucket = buckets[date]
      bucket.merge(converted: bucket[:total], open_quote: open_quote_counts[date] || 0)
    end
  end

  def cohort_channel_counts
    scoped_conversations
      .group(attribution_node(:channel, query.attribution_scope))
      .group_by_period(
        query.group_by, 'conversations.created_at',
        range: query.range, time_zone: query.timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
      )
      .count
  end

  def closed_at_channel_counts
    joined = closed_at_converted_scope
    joined
      .group(attribution_node(:channel, query.attribution_scope))
      .group_by_period(
        query.group_by, 'psr_conversation_stage_transitions.entered_at',
        range: query.range, time_zone: query.timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
      )
      .distinct
      .count(:conversation_id)
  end

  def closed_at_converted_scope
    base = funnel_metrics.closed_at_transitions('converted', base_scope: base_conversations, range: query.range)
    transitions = funnel_metrics.earliest_transitions(base, role: 'converted', range: query.range)
    joined = transitions.joins(:conversation).left_outer_joins(conversation: :psr_conversation_attribution)
    query.attribution_scope == 'first_touch' ? joined.joins(conversation: :contact) : joined
  end

  def group_cohort(scope)
    scope.group_by_period(
      query.group_by, 'conversations.created_at',
      range: query.range, time_zone: query.timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
    ).count
  end

  def group_transitions(transitions)
    transitions.group_by_period(
      query.group_by, 'psr_conversation_stage_transitions.entered_at',
      range: query.range, time_zone: query.timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
    ).distinct.count(:conversation_id)
  end

  def populate_channel_buckets(buckets, grouped)
    grouped.each do |(raw_channel, bucket_date), count|
      bucket = (buckets[bucket_date] ||= empty_bucket(bucket_date))
      bucket[normalize_channel_sym(raw_channel)] += count
      bucket[:total] += count
    end
  end

  def normalize_channel_sym(raw_channel)
    ATTRIBUTED_CHANNELS.include?(raw_channel) ? raw_channel.to_sym : :untracked
  end

  def empty_buckets
    bucket_dates = Conversation.none.group_by_period(
      query.group_by, 'conversations.created_at',
      range: query.range, time_zone: query.timezone, permit: V2::Reports::Attribution::Params::ALLOWED_GROUP_BY
    ).count.keys

    bucket_dates.index_with { |date| empty_bucket(date) }
  end

  def empty_bucket(date)
    {
      timestamp: date.in_time_zone(query.timezone).to_i,
      leads: 0,
      open_quote: 0,
      converted: 0,
      other_leads: 0,
      meta_ads: 0,
      tracked_link: 0,
      other: 0,
      untracked: 0,
      total: 0
    }
  end
end
