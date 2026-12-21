class V2::Reports::TrackingAudit::AlignmentAnalyzer
  AUTOMATIC_METHODS = %w[ref_code ad_payload attribution_rule temporal_window].freeze
  SYSTEM_GENERATED_LABELS = %w[link-rastreado meta-ads].freeze

  def initialize(account:, scoped_conversations:, sample_limit:)
    @account = account
    @scoped_conversations = scoped_conversations
    @sample_limit = sample_limit
  end

  def build
    return empty_result(configured: false) unless configured?
    return empty_result(configured: true) if grouped_tag_runs.empty?

    grouped = compared_scope.group(tracked_origin_node, manual_origin_node).count
    cells = build_cells(grouped)
    totals = compute_totals(cells)
    divergent_pairs = grouped.keys.reject { |tracked, manual| origins_aligned?(tracked, manual) }

    {
      matrix: {
        configured: true,
        excluded_system_labels: excluded_system_labels,
        tracked_origins: cells.pluck(:tracked_origin).uniq.sort,
        manual_origins: cells.pluck(:manual_origin).uniq.sort,
        cells: cells,
        totals: totals
      },
      divergent_samples: build_divergent_samples(divergent_pairs)
    }
  end

  private

  attr_reader :account, :scoped_conversations, :sample_limit

  def configured?
    active_origin_mappings.any?
  end

  def all_origin_mappings
    @all_origin_mappings ||= account.psr_label_mappings.active.by_type('origin').order(priority: :asc, id: :asc).to_a
  end

  def active_origin_mappings
    @active_origin_mappings ||= all_origin_mappings.reject { |m| SYSTEM_GENERATED_LABELS.include?(m.label_title) }
  end

  def excluded_system_labels
    @excluded_system_labels ||= all_origin_mappings.filter_map { |m| m.label_title if SYSTEM_GENERATED_LABELS.include?(m.label_title) }
  end

  EMPTY_TOTALS = { compared: 0, aligned: 0, divergent: 0, alignment_rate: 0.0 }.freeze

  def empty_result(configured:)
    {
      matrix: {
        configured: configured, excluded_system_labels: excluded_system_labels,
        tracked_origins: [], manual_origins: [], cells: [], totals: EMPTY_TOTALS
      },
      divergent_samples: []
    }
  end

  def compared_scope
    @compared_scope ||= begin
      attr_table = Psr::ConversationAttribution.arel_table
      scoped_conversations
        .where(attr_table[:resolution_method].in(AUTOMATIC_METHODS))
        .where(tracked_origin_node.not_eq(nil).and(tracked_origin_node.not_eq('')))
        .where(manual_origin_node.not_eq(nil))
    end
  end

  def tracked_origin_node
    @tracked_origin_node ||= Arel::Nodes::NamedFunction.new(
      'BTRIM',
      [Psr::ConversationAttribution.arel_table[:origin_label]]
    )
  end

  def manual_origin_node
    @manual_origin_node ||= begin
      node = Arel::Nodes::Case.new
      grouped_tag_runs.each do |canonical_value, tag_ids|
        next if tag_ids.empty?

        node = node.when(tagging_exists_node(tag_ids)).then(Arel::Nodes.build_quoted(canonical_value))
      end
      node.else(nil)
    end
  end

  def grouped_tag_runs
    @grouped_tag_runs ||= begin
      tag_ids_by_title = resolve_tag_ids(active_origin_mappings.map(&:label_title))
      runs = []

      active_origin_mappings.each do |mapping|
        tag_ids = tag_ids_by_title[mapping.label_title]
        next if tag_ids.blank?

        if runs.last && runs.last[0] == mapping.canonical_value
          runs.last[1].concat(tag_ids)
          runs.last[1].uniq!
        else
          runs << [mapping.canonical_value, tag_ids.dup]
        end
      end

      runs
    end
  end

  def resolve_tag_ids(titles)
    normalized = titles.compact_blank.uniq
    return {} if normalized.empty?

    tag_table = ActsAsTaggableOn::Tag.arel_table
    lower_name = Arel::Nodes::NamedFunction.new('LOWER', [tag_table[:name]])

    ActsAsTaggableOn::Tag
      .where(lower_name.in(normalized))
      .pluck(lower_name, :id)
      .each_with_object(Hash.new { |hash, key| hash[key] = [] }) do |(name, id), acc|
        acc[name] << id
      end
  end

  def tagging_exists_node(tag_ids)
    taggings = ActsAsTaggableOn::Tagging.arel_table
    predicate = taggings[:taggable_id].eq(Conversation.arel_table[:id])
                                      .and(taggings[:taggable_type].eq('Conversation'))
                                      .and(taggings[:context].eq('labels'))
                                      .and(taggings[:tag_id].in(tag_ids))
    Arel::SelectManager.new(taggings).project(1).where(predicate).exists
  end

  def build_cells(grouped)
    cells = grouped.filter_map do |(tracked, manual), count|
      tracked_clean = tracked.to_s.strip.presence
      manual_clean = manual.to_s.strip.presence
      next unless tracked_clean && manual_clean

      {
        tracked_origin: tracked_clean,
        manual_origin: manual_clean,
        count: count,
        aligned: origins_aligned?(tracked_clean, manual_clean)
      }
    end
    cells.sort_by { |cell| [-cell[:count], cell[:tracked_origin].downcase, cell[:manual_origin].downcase] }
  end

  def compute_totals(cells)
    compared = cells.sum { |cell| cell[:count] }
    aligned = cells.sum { |cell| cell[:aligned] ? cell[:count] : 0 }
    divergent = compared - aligned
    rate = compared.positive? ? ((aligned.to_f / compared) * 100).round(2) : 0.0

    { compared: compared, aligned: aligned, divergent: divergent, alignment_rate: rate }
  end

  def build_divergent_samples(divergent_pairs)
    return [] if divergent_pairs.empty?

    predicate = balanced_or(divergent_pairs.map { |tracked, manual| tracked_origin_node.eq(tracked).and(manual_origin_node.eq(manual)) })
    compared_scope
      .where(predicate)
      .includes(:contact, :inbox, :assignee, :psr_conversation_attribution, :labels)
      .reorder(created_at: :desc, id: :desc)
      .limit(sample_limit)
      .map { |conversation| serialize_divergent(conversation) }
  end

  def serialize_divergent(conversation)
    attribution = conversation.psr_conversation_attribution
    {
      id: conversation.id,
      display_id: conversation.display_id,
      contact_name: conversation.contact&.name,
      inbox_name: conversation.inbox&.name,
      assignee_name: conversation.assignee&.name,
      created_at: conversation.created_at.to_i,
      tracked_origin: attribution&.origin_label.to_s.strip.presence,
      manual_origin: manual_origin_for_conversation(conversation),
      resolution_method: attribution&.resolution_method,
      confidence: attribution&.confidence
    }
  end

  def manual_origin_for_conversation(conversation)
    labels = conversation.labels.to_set { |label| label.name.to_s.strip.downcase }
    active_origin_mappings.find { |mapping| labels.include?(mapping.label_title) }&.canonical_value
  end

  def origins_aligned?(left, right)
    normalize_origin_key(left) == normalize_origin_key(right)
  end

  def normalize_origin_key(value)
    ActiveSupport::Inflector.transliterate(value.to_s).downcase.strip.gsub(/\s+/, ' ')
  end

  def balanced_or(predicates)
    nodes = predicates.dup
    nodes = nodes.each_slice(2).map { |left, right| right ? left.or(right) : left } while nodes.size > 1
    nodes.first
  end
end
