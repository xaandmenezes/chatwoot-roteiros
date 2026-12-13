class Psr::CommercialKanbanQuery
  MAX_CONVERSATIONS = 250

  def initialize(account:, user:)
    @account = account
    @user = user
  end

  def call(filters = {})
    scope = filtered_scope(filters.to_h.with_indifferent_access)
    total_matching = scope.count
    convs = load_conversations(scope)
    last_messages = latest_messages_by_conversation(convs)
    unread_counts = unread_counts_by_conversation(convs)

    {
      stages: serialized_stages,
      conversations: convs.map { |conv| serialize_conversation(conv, last_messages[conv.id], unread_counts[conv.id].to_i) },
      meta: build_meta(total_matching)
    }
  end

  private

  def filtered_scope(params)
    scope = base_scope(params)
    scope = apply_owner_filters(scope, params)
    scope = apply_temperature_filter(scope, params[:temperature])
    apply_search_filter(scope, params[:q])
  end

  def load_conversations(scope)
    scope.includes({ contact: { avatar_attachment: :blob } }, { assignee: { avatar_attachment: :blob } },
                   :inbox, :team, :psr_funnel_stage)
         .reorder(last_activity_at: :desc, id: :desc)
         .limit(MAX_CONVERSATIONS)
         .to_a
  end

  def base_scope(params)
    rel = Conversations::PermissionFilterService.new(@account.conversations, @user, @account).perform
    rel = Ryze::GroupConversations.filter(rel, account: @account, scope: nil)
    apply_status_filter(rel, params[:status].presence || 'open')
  end

  def apply_status_filter(rel, status)
    status_str = status.to_s.strip.downcase
    return rel if status_str == 'all'
    return rel.where(status: status_str) if Conversation.statuses.key?(status_str)

    rel.where(status: 'open')
  end

  def apply_owner_filters(scope, params)
    scope = scope.where(inbox_id: params[:inbox_id].to_i) if params[:inbox_id].present?
    scope = scope.where(team_id: params[:team_id].to_i) if params[:team_id].present?
    apply_assignee_filter(scope, params[:assignee_id])
  end

  def apply_assignee_filter(scope, assignee_id)
    return scope if assignee_id.blank?
    return scope.unassigned if assignee_id.to_s == 'unassigned'

    scope.where(assignee_id: assignee_id.to_i)
  end

  def apply_temperature_filter(scope, temperature)
    return scope if temperature.blank?

    normalized = temperature.to_s.strip.downcase
    scope.where("conversations.custom_attributes ->> 'temperatura_lead' = ?", normalized)
  end

  def apply_search_filter(scope, query)
    term = query.to_s.strip
    return scope if term.blank?

    pattern = "%#{ActiveRecord::Base.sanitize_sql_like(term)}%"
    if can_view_contact_phone?
      scope.left_outer_joins(:contact).where(
        'contacts.name ILIKE :pattern OR contacts.phone_number ILIKE :pattern OR EXISTS (' \
        'SELECT 1 FROM messages WHERE messages.conversation_id = conversations.id ' \
        'AND messages.account_id = conversations.account_id ' \
        'AND messages.message_type != :activity_type AND messages.content ILIKE :pattern)',
        pattern: pattern,
        activity_type: Message.message_types[:activity]
      )
    else
      scope.left_outer_joins(:contact).where(
        "(contacts.name ILIKE :pattern AND (contacts.phone_number IS NULL OR contacts.phone_number = '' OR " \
        "regexp_replace(COALESCE(contacts.name, ''), '\\D', '', 'g') != regexp_replace(contacts.phone_number, '\\D', '', 'g'))) OR EXISTS (" \
        'SELECT 1 FROM messages WHERE messages.conversation_id = conversations.id ' \
        'AND messages.account_id = conversations.account_id ' \
        'AND messages.message_type != :activity_type AND messages.content ILIKE :pattern)',
        pattern: pattern,
        activity_type: Message.message_types[:activity]
      )
    end
  end

  def latest_messages_by_conversation(convs)
    ids = convs.map(&:id)
    return {} if ids.empty?

    @account.messages
            .where(conversation_id: ids)
            .where.not(message_type: :activity)
            .select(Arel.sql('DISTINCT ON (conversation_id) id, conversation_id, content, message_type, private, content_type, created_at'))
            .reorder(conversation_id: :asc, created_at: :desc, id: :desc)
            .index_by(&:conversation_id)
  end

  def unread_counts_by_conversation(convs)
    ids = convs.map(&:id)
    return {} if ids.empty?

    conversations = Conversation.arel_table
    messages = Message.arel_table
    last_seen = Arel::Nodes::NamedFunction.new('COALESCE', [conversations[:agent_last_seen_at], Arel::Nodes.build_quoted('-infinity')])

    @account.messages
            .joins(:conversation)
            .where(conversation_id: ids, message_type: :incoming)
            .where(Message.not_historical_condition)
            .where(messages[:created_at].gt(last_seen))
            .reorder(nil)
            .group(:conversation_id)
            .count
  end

  def serialized_stages
    @account.psr_funnel_stages.ordered.map do |s|
      { id: s.id, name: s.name, slug: s.slug, role: s.role, position: s.position, color: s.color, label_titles: s.label_titles, active: s.active }
    end
  end

  def serialize_conversation(conv, last_msg, unread_count)
    attrs = conv.custom_attributes || {}
    {
      id: conv.display_id, internal_id: conv.id, inbox_id: conv.inbox_id, team_id: conv.team_id,
      status: conv.status, psr_funnel_stage_id: conv.psr_funnel_stage_id,
      temperatura_lead: attrs['temperatura_lead'], custom_attributes: attrs,
      last_activity_at: conv.last_activity_at&.iso8601, unread_count: unread_count,
      contact: serialize_contact(conv.contact), assignee: serialize_assignee(conv.assignee),
      inbox: serialize_inbox(conv.inbox), team: serialize_team(conv.team),
      last_message: serialize_last_message(last_msg)
    }
  end

  def serialize_contact(contact)
    return nil if contact.blank?

    can_view = can_view_contact_phone?
    {
      id: contact.id,
      name: can_view ? contact.name : Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number),
      phone_number: can_view ? contact.phone_number : nil,
      phone_hidden: !can_view && contact.phone_number.present?,
      email: contact.email,
      thumbnail: contact.avatar_url
    }
  end

  def can_view_contact_phone?
    Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
  end

  def serialize_assignee(assignee)
    return nil if assignee.blank?

    { id: assignee.id, name: assignee.name, available_name: assignee.available_name, thumbnail: assignee.avatar_url }
  end

  def serialize_inbox(inbox)
    return nil if inbox.blank?

    { id: inbox.id, name: inbox.name, channel_type: inbox.channel_type }
  end

  def serialize_team(team)
    return nil if team.blank?

    { id: team.id, name: team.name }
  end

  def serialize_last_message(message)
    return nil if message.blank?

    {
      id: message.id, content: message.content.to_s.truncate(200).presence,
      message_type: message.message_type, private: message.private?,
      content_type: message.content_type, created_at: message.created_at&.iso8601
    }
  end

  def build_meta(total_matching)
    {
      total_matching: total_matching,
      agents: @account.users.includes(avatar_attachment: :blob).order(:name).map do |u|
        { id: u.id, name: u.name, available_name: u.available_name, thumbnail: u.avatar_url }
      end,
      inboxes: accessible_inboxes.order(:name).pluck(:id, :name, :channel_type).map do |id, name, channel|
        { id: id, name: name, channel_type: channel }
      end,
      teams: @account.teams.order(:name).pluck(:id, :name).map { |id, name| { id: id, name: name } }
    }
  end

  def accessible_inboxes
    admin = AccountUser.find_by(account_id: @account.id, user_id: @user.id)&.administrator?
    admin ? @account.inboxes : @user.inboxes.where(account_id: @account.id)
  end
end
