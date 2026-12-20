module V2::Reports::Attribution::FieldNodes
  ATTRIBUTED_CHANNELS = %w[meta_ads tracked_link other].freeze
  STRUCTURED_COLUMNS = {
    'session' => {
      channel: :origin_channel,
      source: :utm_source,
      medium: :utm_medium,
      campaign: :utm_campaign,
      content: :utm_content,
      ad_id: :ad_id,
      ref_code: :ref_code
    }.freeze,
    'first_touch' => {
      channel: :origin_channel,
      source: :first_touch_source,
      medium: :first_touch_medium,
      campaign: :first_touch_campaign,
      content: :utm_content,
      ad_id: :ad_id,
      ref_code: :ref_code
    }.freeze
  }.freeze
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

  def attribution_node(field, attribution_scope)
    return effective_channel_node(attribution_scope) if field == :channel

    structured = Psr::ConversationAttribution.arel_table[STRUCTURED_COLUMNS.fetch(attribution_scope).fetch(field)]
    legacy = legacy_attribution_node(field, attribution_scope)

    if attribution_scope == 'first_touch' && %i[content ad_id ref_code].include?(field)
      Arel::Nodes::NamedFunction.new('COALESCE', [legacy, structured])
    else
      Arel::Nodes::NamedFunction.new('COALESCE', [structured, legacy])
    end
  end

  def effective_channel_node(attribution_scope)
    attr_table = Psr::ConversationAttribution.arel_table
    legacy = legacy_attribution_node(:channel, attribution_scope)
    meta_condition = attr_table[:origin_channel].eq('meta_ads').or(attr_table[:resolution_method].eq('ad_payload'))
    tracked_link_condition = attr_table[:origin_channel].eq('tracked_link')
                                                        .or(attr_table[:resolution_method].in(%w[ref_code temporal_window]))
    structured_channel = Arel::Nodes::Case.new
                                          .when(meta_condition).then(Arel::Nodes.build_quoted('meta_ads'))
                                          .when(tracked_link_condition).then(Arel::Nodes.build_quoted('tracked_link'))
                                          .when(attr_table[:id].not_eq(nil)).then(Arel::Nodes.build_quoted('other'))
                                          .else(nil)

    if attribution_scope == 'first_touch'
      Arel::Nodes::NamedFunction.new('COALESCE', [legacy, structured_channel])
    else
      Arel::Nodes::NamedFunction.new('COALESCE', [structured_channel, legacy])
    end
  end

  def legacy_attribution_node(field, attribution_scope)
    table = attribution_scope == 'first_touch' ? Contact.arel_table : Conversation.arel_table
    key = ATTRIBUTION_KEYS.fetch(attribution_scope).fetch(field)
    json_text_node(table, :custom_attributes, key)
  end

  def json_text_node(table, column, key)
    Arel::Nodes::InfixOperation.new('->>', table[column], Arel::Nodes.build_quoted(key))
  end

  def cohort_summary_totals(scope, attribution_scope)
    counts = scope.group(attribution_node(:channel, attribution_scope)).count
    by_channel = counts.each_with_object({ meta_ads: 0, tracked_link: 0, other: 0, untracked: 0 }) do |(raw, count), totals|
      totals[ATTRIBUTED_CHANNELS.include?(raw) ? raw.to_sym : :untracked] += count
    end
    statuses = scope.group(:status).count
    {
      by_channel: by_channel,
      status_totals: { open: statuses['open'].to_i + statuses[0].to_i, resolved: statuses['resolved'].to_i + statuses[1].to_i }
    }
  end
end
