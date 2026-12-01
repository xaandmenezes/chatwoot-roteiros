class V2::Reports::Attribution::LabelMappingNodeBuilder
  def initialize(account:, mapping_type:)
    @account = account
    @mapping_type = mapping_type.to_s
  end

  def build
    attr_col = Psr::ConversationAttribution.arel_table[@mapping_type.to_sym]
    trimmed = Arel::Nodes::NamedFunction.new('BTRIM', [attr_col])
    node = Arel::Nodes::Case.new
                            .when(trimmed.not_eq(nil).and(trimmed.not_eq('')))
                            .then(trimmed)

    grouped_tag_runs.each do |canonical_value, tag_ids|
      next if tag_ids.empty?

      node = node.when(tagging_exists_node(tag_ids)).then(Arel::Nodes.build_quoted(canonical_value))
    end

    node.else(nil)
  end

  private

  attr_reader :account, :mapping_type

  def grouped_tag_runs
    mappings = active_mappings
    return [] if mappings.empty?

    tag_ids_by_title = resolve_tag_ids(mappings.map(&:label_title))
    runs = []

    mappings.each do |mapping|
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

  def active_mappings
    account.psr_label_mappings
           .active
           .by_type(mapping_type)
           .order(priority: :asc, id: :asc)
           .to_a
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
    conversations = Conversation.arel_table

    Arel::SelectManager.new(taggings)
                       .project(1)
                       .where(
                         taggings[:taggable_id].eq(conversations[:id])
                           .and(taggings[:taggable_type].eq('Conversation'))
                           .and(taggings[:context].eq('labels'))
                           .and(taggings[:tag_id].in(tag_ids))
                       )
                       .exists
  end
end
