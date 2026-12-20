class V2::Reports::Attribution::ViewDefinition
  include V2::Reports::Attribution::FieldNodes

  TUPLE_FILTER_BATCH_SIZE = 100

  def self.origin_type_for(resolution_method:, origin_channel: nil, legacy_channel: nil)
    V2::Reports::Attribution::ViewNormalizer.origin_type_for(
      resolution_method: resolution_method,
      origin_channel: origin_channel,
      legacy_channel: legacy_channel
    )
  end

  def initialize(account:, view:, attribution_scope:)
    @account = account
    @view = view.to_s
    @attribution_scope = attribution_scope.to_s
    @normalizer = V2::Reports::Attribution::ViewNormalizer.new(view: @view, attribution_scope: @attribution_scope)
  end

  delegate :normalize_tuple, :row_descriptor, :drilldown_target, to: :normalizer

  def prepare_scope(scope)
    return scope unless view == 'first_touch_bridge' && attribution_scope != 'first_touch'

    scope.joins(:contact)
  end

  def dimension_nodes
    @dimension_nodes ||= case view
                         when 'origin' then origin_nodes
                         when 'campaigns' then campaigns_nodes
                         when 'first_touch_bridge' then first_touch_bridge_nodes
                         when 'passeio' then [label_mapped_node(:passeio)]
                         when 'travel_month' then [label_mapped_node(:travel_month)]
                         else raise ArgumentError, "Invalid view: #{view}"
                         end
  end

  def filter_scope(scope, target)
    prepared = prepare_scope(scope)
    return filter_label_mapped_scope(prepared, target) if %w[passeio travel_month].include?(view)

    matching_tuples = distinct_matching_tuples(prepared, target)
    return prepared.none if matching_tuples.empty?

    filter_by_tuples(prepared, matching_tuples)
  end

  def filter_by_tuples(prepared, matching_tuples)
    return prepared.where(balanced_or(matching_tuples.map { |tuple| tuple_predicate(tuple) })) if matching_tuples.size <= TUPLE_FILTER_BATCH_SIZE

    matching_ids = matching_tuples.each_slice(TUPLE_FILTER_BATCH_SIZE).flat_map do |batch|
      prepared.where(balanced_or(batch.map { |tuple| tuple_predicate(tuple) })).pluck(:id)
    end
    matching_ids.empty? ? prepared.none : prepared.where(id: matching_ids.uniq)
  end

  private

  attr_reader :account, :view, :attribution_scope, :normalizer

  def attr_table
    Psr::ConversationAttribution.arel_table
  end

  def label_mapped_node(mapping_type)
    V2::Reports::Attribution::LabelMappingNodeBuilder.new(account: account, mapping_type: mapping_type).build
  end

  def nullif_blank(node)
    trimmed = Arel::Nodes::NamedFunction.new('BTRIM', [node])
    Arel::Nodes::NamedFunction.new('NULLIF', [trimmed, Arel::Nodes.build_quoted('')])
  end

  def effective_first_touch_source_node
    ft_source = nullif_blank(attr_table[:first_touch_source])
    lead_source = nullif_blank(legacy_attribution_node(:source, 'first_touch'))
    Arel::Nodes::NamedFunction.new('COALESCE', [ft_source, lead_source])
  end

  def guarded_first_touch_referrer_node
    effective_source = effective_first_touch_source_node
    lowered_source = Arel::Nodes::NamedFunction.new('LOWER', [effective_source])
    generic_source = effective_source.eq(nil).or(lowered_source.in(['', 'site', 'website']))

    Arel::Nodes::Case.new
                     .when(first_touch_resolved_node.eq(nil).and(generic_source))
                     .then(attr_table[:first_touch_referrer])
                     .else(nil)
  end

  def first_touch_resolved_node
    evidence_origin = nullif_blank(json_text_node(attr_table, :evidence, 'first_touch_origin'))
    lp = attr_table[:first_touch_landing_path]
    google_param = lp.matches('%gclid=%').or(lp.matches('%wbraid=%')).or(lp.matches('%gbraid=%')).or(lp.matches('%gad_source=%'))
    ad_network = Arel::Nodes::Case.new
                                  .when(google_param).then(Arel::Nodes.build_quoted('Google Ads'))
                                  .when(lp.matches('%ttclid=%')).then(Arel::Nodes.build_quoted('TikTok Ads'))
                                  .else(nil)

    Arel::Nodes::NamedFunction.new('COALESCE', [evidence_origin, ad_network])
  end

  def origin_nodes
    return first_touch_origin_nodes if attribution_scope == 'first_touch'

    [
      attr_table[:resolution_method],
      attr_table[:origin_label],
      attr_table[:origin_channel],
      attr_table[:utm_source],
      attr_table[:utm_medium],
      attr_table[:route_name],
      legacy_attribution_node(:channel, 'session'),
      legacy_attribution_node(:source, 'session'),
      legacy_attribution_node(:medium, 'session')
    ]
  end

  def first_touch_origin_nodes
    [
      attr_table[:resolution_method],
      guarded_first_touch_referrer_node,
      attr_table[:origin_channel],
      attr_table[:first_touch_source],
      attr_table[:first_touch_medium],
      attr_table[:route_name],
      legacy_attribution_node(:channel, 'first_touch'),
      legacy_attribution_node(:source, 'first_touch'),
      legacy_attribution_node(:medium, 'first_touch'),
      first_touch_resolved_node
    ]
  end

  def campaigns_nodes
    scope_name = attribution_scope == 'first_touch' ? 'first_touch' : 'session'
    campaign_cols = if scope_name == 'first_touch'
                      [attr_table[:first_touch_campaign], attr_table[:first_touch_campaign]]
                    else
                      [attr_table[:campaign_label], attr_table[:utm_campaign]]
                    end

    [
      *campaign_cols,
      legacy_attribution_node(:campaign, scope_name),
      attr_table[:content_label],
      attr_table[:ad_title],
      attr_table[:utm_content],
      legacy_attribution_node(:content, scope_name),
      *origin_nodes
    ]
  end

  def first_touch_bridge_nodes
    [
      attr_table[:first_touch_source],
      attr_table[:first_touch_medium],
      guarded_first_touch_referrer_node,
      legacy_attribution_node(:source, 'first_touch'),
      legacy_attribution_node(:medium, 'first_touch'),
      legacy_attribution_node(:channel, 'first_touch'),
      first_touch_resolved_node,
      attr_table[:route_name],
      attr_table[:route_slug],
      attr_table[:origin_label],
      attr_table[:origin_channel],
      attr_table[:utm_source],
      attr_table[:utm_medium],
      legacy_attribution_node(:source, 'session'),
      legacy_attribution_node(:medium, 'session'),
      legacy_attribution_node(:channel, 'session')
    ]
  end

  def filter_label_mapped_scope(scope, target)
    value = target.fetch(view.to_sym)
    node = dimension_nodes.first
    value.nil? ? scope.where(node.eq(nil)) : scope.where(node.eq(value))
  end

  def distinct_matching_tuples(scope, target)
    raw_tuples = scope.reorder(nil).distinct.pluck(*dimension_nodes)
    raw_tuples.select do |raw|
      tuple = dimension_nodes.size == 1 ? [raw] : raw
      normalize_tuple(tuple) == target
    end
  end

  def tuple_predicate(raw_tuple)
    values = dimension_nodes.size == 1 ? [raw_tuple] : raw_tuple
    dimension_nodes.zip(values).map do |node, value|
      value.nil? ? node.eq(nil) : node.eq(value)
    end.reduce(:and)
  end

  def balanced_or(predicates)
    nodes = predicates.dup
    nodes = nodes.each_slice(2).map { |left, right| right ? left.or(right) : left } while nodes.size > 1
    nodes.first
  end
end
