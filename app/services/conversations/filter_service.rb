class Conversations::FilterService < FilterService
  ATTRIBUTE_MODEL = 'conversation_attribute'.freeze

  def initialize(params, user, account)
    @account = account
    super(params, user)
  end

  def perform
    validate_query_operator
    @conversations = query_builder(@filters['conversations'])
    @conversations = Ryze::GroupConversations.filter(@conversations, account: @account, scope: @params[:whatsapp_scope])
    mine_count, waiting_count, unassigned_count, all_count = set_count_for_all_conversations
    assigned_count = all_count - unassigned_count

    {
      conversations: conversations,
      count: {
        mine_count: mine_count,
        waiting_count: waiting_count,
        assigned_count: assigned_count,
        unassigned_count: unassigned_count,
        all_count: all_count
      }
    }
  end

  def base_relation
    # :messages is deliberately not preloaded: the list payload fetches messages through
    # scoped queries (last message, last_non_activity_message), which bypass the preload.
    conversations = @account.conversations.includes(
      :taggings, { assignee: { avatar_attachment: [:blob] } }, { contact: { avatar_attachment: [:blob] } }, :team,
      :contact_inbox
    ).preload(
      inbox: :channel,
      ai_assignee: { avatar_attachment: [:blob] }
    )
    conversations = conversations.left_outer_joins(:contact) if contact_attribute_filter_present?

    Conversations::PermissionFilterService.new(
      conversations,
      @user,
      @account,
      plan_hint_selective_filter: label_filter_present?
    ).perform
  end

  def current_page
    @params[:page] || 1
  end

  def filter_config
    {
      entity: 'Conversation',
      table_name: 'conversations'
    }
  end

  def conversations
    Conversations::SortService.apply(@conversations, @params[:sort_by], stable: @params[:whatsapp_scope].present?).page(current_page)
  end

  def handle_nil_filter(query_hash, current_index)
    explicit = query_hash['custom_attribute_type'].presence
    query = custom_attribute_query(query_hash, explicit || 'conversation_attribute', current_index)
    return query if query.present? || explicit.present?

    custom_attribute_query(query_hash, 'contact_attribute', current_index)
  end

  private

  # The planner hint only pays off when the label condition positively narrows the
  # result set: `equal_to` joined by AND. Negative/presence operators or an OR in the
  # payload leave the result broad, where the inbox index is the better driver.
  def label_filter_present?
    payload = @params[:payload].to_a
    return false if payload.any? { |query_hash| query_hash[:query_operator].to_s.casecmp('or').zero? }

    payload.any? { |query_hash| query_hash[:attribute_key] == 'labels' && query_hash[:filter_operator] == 'equal_to' }
  end

  def contact_attribute_filter_present?
    payload = @params[:payload].to_a
    return false if payload.empty?

    contact_keys = @account.custom_attribute_definitions.where(attribute_model: :contact_attribute).pluck(:attribute_key).to_set
    payload.any? do |query_hash|
      query_hash[:custom_attribute_type] == 'contact_attribute' || contact_keys.include?(query_hash[:attribute_key].to_s)
    end
  end
end
