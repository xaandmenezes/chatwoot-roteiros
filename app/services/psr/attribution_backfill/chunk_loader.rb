class Psr::AttributionBackfill::ChunkLoader
  MessageSnapshot = Data.define(:id, :content, :content_attributes, :created_at)
  ChunkData = Data.define(
    :attributions,
    :first_inbound_messages,
    :ref_code_messages,
    :conversation_labels,
    :contact_labels,
    :active_stage_ids
  )

  def initialize(account:, config:)
    @account = account
    @config = config
    @window_start = config[:since] || config[:days_back].days.ago.utc
  end

  def fetch_batch(cursor_time:, cursor_id:, limit:)
    scope = apply_cursor(base_conversations_scope, cursor_time, cursor_id)
    scope.includes(:contact, :contact_inbox)
         .order(created_at: :asc, id: :asc)
         .limit(limit)
         .to_a
  end

  def load(conversations)
    conv_ids = conversations.map(&:id)
    contact_ids = @config[:include_contact_labels] ? conversations.filter_map(&:contact_id).uniq : []

    ChunkData.new(
      attributions: load_attributions(conv_ids),
      first_inbound_messages: load_first_inbound_messages(conv_ids),
      ref_code_messages: load_ref_code_messages(conv_ids),
      conversation_labels: load_labels(taggable_type: 'Conversation', taggable_ids: conv_ids),
      contact_labels: load_labels(taggable_type: 'Contact', taggable_ids: contact_ids),
      active_stage_ids: load_active_stage_ids(conv_ids)
    )
  end

  private

  def base_conversations_scope
    scope = @account.conversations
    scope = scope.where(inbox_id: @config[:inbox_id]) if @config[:inbox_id].present?
    apply_time_bounds(scope)
  end

  def apply_time_bounds(scope)
    table = Conversation.arel_table
    scope = apply_lower_bound(scope, table)
    scope = scope.where(table[:created_at].lteq(@config[:until_at])) if @config[:until_at].present?
    scope
  end

  def apply_lower_bound(scope, table)
    return scope if @config[:cursor_id].present?

    scope.where(table[:created_at].gteq(@window_start))
  end

  def apply_cursor(scope, cursor_time, cursor_id)
    return scope if cursor_time.nil? || cursor_id.nil?

    table = Conversation.arel_table
    predicate = table[:created_at].gt(cursor_time)
                                  .or(table[:created_at].eq(cursor_time).and(table[:id].gt(cursor_id)))
    scope.where(predicate)
  end

  def load_attributions(conversation_ids)
    return {} if conversation_ids.empty?

    Psr::ConversationAttribution.where(account_id: @account.id, conversation_id: conversation_ids)
                                .index_by(&:conversation_id)
  end

  def load_first_inbound_messages(conversation_ids)
    min_timestamps = earliest_inbound_timestamps(conversation_ids)
    return {} if min_timestamps.empty?

    result = {}
    first_inbound_rows(min_timestamps).each do |conv_id, id, content, content_attributes, created_at|
      next unless min_timestamps[conv_id] == created_at

      result[conv_id] ||= MessageSnapshot.new(
        id: id,
        content: content,
        content_attributes: content_attributes.is_a?(Hash) ? content_attributes : {},
        created_at: created_at
      )
    end
    result
  end

  def earliest_inbound_timestamps(conversation_ids)
    return {} if conversation_ids.empty?

    inbound_messages_scope(conversation_ids).group(:conversation_id).minimum(:created_at)
  end

  def first_inbound_rows(min_timestamps)
    inbound_messages_scope(min_timestamps.keys)
      .where(created_at: min_timestamps.values.uniq)
      .order(conversation_id: :asc, created_at: :asc, id: :asc)
      .pluck(:conversation_id, :id, :content, :content_attributes, :created_at)
  end

  def load_ref_code_messages(conversation_ids)
    return {} if conversation_ids.empty?

    result = {}
    ref_code_message_rows(conversation_ids).each do |conv_id, id, content, created_at|
      next if result.key?(conv_id)

      code = extract_single_ref_code(content)
      next if code.blank?

      result[conv_id] = { code: code, message_id: id, created_at: created_at }
    end
    result
  end

  def ref_code_message_rows(conversation_ids)
    content_col = Message.arel_table[:content]
    inbound_messages_scope(conversation_ids)
      .where(content_col.matches('%ref%:%'))
      .order(conversation_id: :asc, created_at: :asc, id: :asc)
      .pluck(:conversation_id, :id, :content, :created_at)
  end

  def extract_single_ref_code(content)
    codes = content.to_s.scan(Messages::MessageBuilder::REF_CODE_PATTERN).flatten.map(&:upcase).uniq
    codes.first if codes.one?
  end

  def inbound_messages_scope(conversation_ids)
    Message.reorder(nil)
           .where(account_id: @account.id, conversation_id: conversation_ids, message_type: :incoming, private: false)
  end

  def load_labels(taggable_type:, taggable_ids:)
    return {} if taggable_ids.empty?

    tag_name = ActsAsTaggableOn::Tag.arel_table[:name]
    rows = ActsAsTaggableOn::Tagging
           .joins(:tag)
           .where(taggable_id: taggable_ids, taggable_type: taggable_type, context: 'labels')
           .order(tag_name.asc)
           .pluck(:taggable_id, tag_name)

    grouped = Hash.new { |hash, key| hash[key] = [] }
    rows.each { |taggable_id, name| grouped[taggable_id] << name.to_s.strip if name.present? }
    grouped
  end

  def load_active_stage_ids(conversation_ids)
    return {} if conversation_ids.empty? || !@config[:sync_stage_transitions]

    rows = Psr::ConversationStageTransition
           .active
           .where(account_id: @account.id, conversation_id: conversation_ids)
           .pluck(:conversation_id, :stage_id)

    grouped = Hash.new { |hash, key| hash[key] = Set.new }
    rows.each { |conv_id, stage_id| grouped[conv_id] << stage_id }
    grouped
  end
end
