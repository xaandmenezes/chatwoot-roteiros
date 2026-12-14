class MessageFinder
  MESSAGE_ID_MAX = 2_147_483_647

  def initialize(conversation, params)
    @conversation = conversation
    @params = params
  end

  def perform
    current_messages
  end

  private

  def conversation_messages
    @conversation.messages.includes(:attachments, :sender, sender: { avatar_attachment: [:blob] })
  end

  def messages
    return conversation_messages if @params[:filter_internal_messages].blank?

    conversation_messages.where.not('private = ? OR message_type = ?', true, 2)
  end

  def current_messages
    return messages.none if oversized_message_id?(@params[:after])

    if @params[:after].present? && @params[:before].present?
      messages_between(normalized_message_id(@params[:after]), @params[:before].to_i)
    elsif @params[:before].present?
      messages_before(@params[:before].to_i)
    elsif @params[:after].present?
      messages_after(normalized_message_id(@params[:after]))
    else
      messages_latest
    end
  end

  def messages_after(after_id)
    scope = after_filter_scope(after_id)
    scope.reorder(created_at: :asc, id: :asc).limit(100)
  end

  def messages_before(before_id)
    return messages_latest if oversized_message_id?(before_id)

    scope = before_filter_scope(normalized_message_id(before_id))
    scope.reorder(created_at: :desc, id: :desc).limit(20).reverse
  end

  def messages_between(after_id, before_id)
    normalized_before_id = normalized_message_id(before_id) unless oversized_message_id?(before_id)
    cursors = load_cursors([after_id, normalized_before_id].compact)

    scope = messages.where(after_condition(after_id, cursors[after_id], inclusive: true))
    scope = scope.where(before_condition(normalized_before_id, cursors[normalized_before_id])) if normalized_before_id
    scope.reorder(created_at: :asc, id: :asc).limit(1000)
  end

  def messages_latest
    messages.reorder(created_at: :desc, id: :desc).limit(20).reverse
  end

  def before_filter_scope(before_id)
    cursor = load_cursors([before_id])[before_id]
    messages.where(before_condition(before_id, cursor))
  end

  def after_filter_scope(after_id)
    cursor = load_cursors([after_id])[after_id]
    messages.where(after_condition(after_id, cursor, inclusive: false))
  end

  def load_cursors(ids)
    @conversation.messages.select(:id, :created_at).where(id: ids.uniq).index_by(&:id)
  end

  def before_condition(before_id, cursor)
    arel = Message.arel_table
    return arel[:id].lt(before_id) if cursor.blank?

    arel[:created_at].lt(cursor.created_at).or(
      arel[:created_at].eq(cursor.created_at).and(arel[:id].lt(cursor.id))
    )
  end

  def after_condition(after_id, cursor, inclusive:)
    arel = Message.arel_table
    id_comparison = inclusive ? :gteq : :gt
    return arel[:id].public_send(id_comparison, after_id) if cursor.blank?

    arel[:created_at].gt(cursor.created_at).or(
      arel[:created_at].eq(cursor.created_at).and(arel[:id].public_send(id_comparison, cursor.id))
    )
  end

  def normalized_message_id(value)
    value.to_i.clamp(0, MESSAGE_ID_MAX)
  end

  def oversized_message_id?(value)
    value.to_i > MESSAGE_ID_MAX
  end
end

MessageFinder.prepend_mod_with('MessageFinder')
