class Psr::BacklogCleanup::ChunkLoader
  CHAT_MESSAGE_TYPES = %i[incoming outgoing].freeze

  ChunkData = Data.define(:last_messages, :viari_contact_ids, :contact_labels, :conversation_labels)

  def initialize(account:)
    @account = account
  end

  def load(conversations)
    conv_ids = conversations.map(&:id)
    contact_ids = conversations.filter_map(&:contact_id).uniq

    ChunkData.new(
      last_messages: load_last_messages(conv_ids),
      viari_contact_ids: load_viari_contact_ids(contact_ids),
      contact_labels: load_labels(taggable_type: 'Contact', taggable_ids: contact_ids),
      conversation_labels: load_labels(taggable_type: 'Conversation', taggable_ids: conv_ids)
    )
  end

  def max_chat_timestamps(conversation_ids)
    return {} if conversation_ids.empty?

    chat_messages_scope(conversation_ids).group(:conversation_id).maximum(:created_at)
  end

  private

  def load_last_messages(conversation_ids)
    max_timestamps = max_chat_timestamps(conversation_ids)
    return {} if max_timestamps.empty?

    result = {}
    rows = latest_message_rows(max_timestamps)
    rows.each do |conv_id, message_type, created_at|
      result[conv_id] ||= { message_type: message_type.to_s, created_at: created_at }
    end
    result
  end

  def latest_message_rows(max_timestamps)
    Message.reorder(nil)
           .where(account_id: @account.id, message_type: CHAT_MESSAGE_TYPES, private: false)
           .where(%i[conversation_id created_at] => max_timestamps.to_a)
           .order(conversation_id: :asc, id: :desc)
           .pluck(:conversation_id, :message_type, :created_at)
  end

  def chat_messages_scope(conversation_ids)
    Message.reorder(nil)
           .where(account_id: @account.id, conversation_id: conversation_ids, message_type: CHAT_MESSAGE_TYPES, private: false)
  end

  def load_viari_contact_ids(contact_ids)
    return Set.new if contact_ids.empty?

    Viari::ContactLink.where(contact_id: contact_ids).distinct.pluck(:contact_id).to_set
  end

  def load_labels(taggable_type:, taggable_ids:)
    return {} if taggable_ids.empty?

    tag_name = ActsAsTaggableOn::Tag.arel_table[:name]
    rows = ActsAsTaggableOn::Tagging
           .joins(:tag)
           .where(taggable_id: taggable_ids, taggable_type: taggable_type, context: 'labels')
           .pluck(:taggable_id, tag_name)

    grouped = Hash.new { |hash, key| hash[key] = Set.new }
    rows.each { |taggable_id, name| grouped[taggable_id] << name.to_s.strip.downcase if name.present? }
    grouped
  end
end
