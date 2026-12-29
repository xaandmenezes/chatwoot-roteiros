class ConversationFinder
  attr_reader :current_user, :current_account, :params

  DEFAULT_STATUS = 'open'.freeze
  # assumptions
  # inbox_id if not given, take from all conversations, else specific to inbox
  # assignee_type if not given, take 'all'
  # conversation_status if not given, take 'open'

  # response of this class will be of type
  # {conversations: [array of conversations], count: {open: count, resolved: count}}

  # params
  # assignee_type, inbox_id, :status

  def initialize(current_user, params)
    @current_user = current_user
    @current_account = current_user.account
    @is_admin = current_account.account_users.find_by(user_id: current_user.id)&.administrator?
    @params = params
  end

  def perform
    set_up

    mine_count, waiting_count, unassigned_count, all_count = set_count_for_all_conversations
    assigned_count = all_count - unassigned_count

    filter_by_assignee_type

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

  def perform_meta_only
    set_up

    mine_count, waiting_count, unassigned_count, all_count = set_count_for_all_conversations
    assigned_count = all_count - unassigned_count

    {
      count: {
        mine_count: mine_count,
        waiting_count: waiting_count,
        assigned_count: assigned_count,
        unassigned_count: unassigned_count,
        all_count: all_count
      }
    }
  end

  private

  def set_up
    set_inboxes
    set_team
    set_assignee_type

    find_all_conversations
    @conversations = Ryze::GroupConversations.filter(@conversations, account: current_account, scope: params[:whatsapp_scope])
    filter_by_status unless params[:q].present? && params[:status].blank?
    filter_by_team
    filter_by_labels
    filter_by_query
    filter_by_source_id
  end

  def set_inboxes
    @inbox_ids = if params[:inbox_id]
                   @current_user.assigned_inboxes.where(id: params[:inbox_id])
                 else
                   @current_user.assigned_inboxes.pluck(:id)
                 end
  end

  def set_assignee_type
    @assignee_type = params[:assignee_type]
  end

  def set_team
    @team = current_account.teams.find(params[:team_id]) if params[:team_id]
  end

  def find_conversation_by_inbox
    @conversations = current_account.conversations

    return unless params[:inbox_id]

    @conversations = @conversations.where(inbox_id: @inbox_ids)
  end

  def find_all_conversations
    find_conversation_by_inbox
    # Apply permission-based filtering
    @conversations = Conversations::PermissionFilterService.new(
      @conversations,
      current_user,
      current_account
    ).perform
    filter_by_conversation_type if params[:conversation_type]
    @conversations
  end

  def filter_by_assignee_type
    case @assignee_type
    when 'me'
      @conversations = Conversations::SharedAccess.mine_scope(@conversations, current_user, account: current_account)
    when 'waiting'
      @conversations = Conversations::WaitingInitialReply.scope(@conversations.assigned_to(current_user))
    when 'unassigned'
      @conversations = @conversations.unassigned
    when 'assigned'
      @conversations = @conversations.assigned
    end
    @conversations
  end

  def filter_by_conversation_type
    case @params[:conversation_type]
    when 'mention'
      conversation_ids = current_account.mentions.where(user: current_user).pluck(:conversation_id)
      @conversations = @conversations.where(id: conversation_ids)
    when 'participating'
      participant_conversation_ids = ConversationParticipant.where(account_id: current_account.id, user_id: current_user.id).select(:conversation_id)
      @conversations = @conversations.where(id: participant_conversation_ids)
    when 'unattended'
      @conversations = @conversations.unattended
    end
    @conversations
  end

  def filter_by_query
    query = params[:q].to_s.strip
    return if query.blank?

    can_view_phone = Contacts::PiiVisibility.can_view_phone?(user: current_user, account: current_account)
    bindings, digits_param = Contacts::PiiRedactor.search_bindings(query, can_view_phone: can_view_phone)
    contact_sql = Contacts::PiiRedactor.conversation_search_sql(can_view_phone: can_view_phone, digits_param: digits_param)
    return @conversations = @conversations.joins(:contact).where(contact_sql, bindings) if params[:search_scope] == 'contact'

    message_exists_sql = 'EXISTS (SELECT 1 FROM messages WHERE messages.conversation_id = conversations.id ' \
                         'AND messages.message_type IN (:message_types) AND messages.content ILIKE :search)'
    bindings[:message_types] = [Message.message_types[:incoming], Message.message_types[:outgoing]]

    @conversations = @conversations.joins(:contact).where("(#{contact_sql}) OR #{message_exists_sql}", bindings)
  end

  def filter_by_status
    return if params[:status] == 'all'

    @conversations = @conversations.where(status: params[:status] || DEFAULT_STATUS)
  end

  def filter_by_team
    return unless @team

    @conversations = @conversations.where(team: @team)
  end

  def filter_by_labels
    return unless params[:labels]

    @conversations = @conversations.tagged_with(params[:labels], any: true)
  end

  def filter_by_source_id
    return unless params[:source_id]

    @conversations = @conversations.joins(:contact_inbox)
    @conversations = @conversations.where(contact_inboxes: { source_id: params[:source_id] })
  end

  def set_count_for_all_conversations
    return legacy_count_for_all_conversations if @conversations.limit_value || @conversations.offset_value || @conversations.eager_loading?

    counts = @conversations.unscope(:order).pick(
      Arel.sql("COUNT(*) FILTER (WHERE #{Conversations::SharedAccess.mine_filter_sql_for_user(current_user.id, account: current_account)})"),
      Arel.sql("COUNT(*) FILTER (WHERE #{Conversations::WaitingInitialReply.filter_sql_for_user(current_user.id)})"),
      Arel.sql('COUNT(*) FILTER (WHERE conversations.assignee_id IS NULL AND conversations.assignee_agent_bot_id IS NULL)'),
      Arel.sql('COUNT(*)')
    )
    counts || [0, 0, 0, 0]
  end

  def legacy_count_for_all_conversations
    [
      Conversations::SharedAccess.mine_scope(@conversations, current_user, account: current_account).count,
      Conversations::WaitingInitialReply.scope(@conversations.assigned_to(current_user)).count,
      @conversations.unassigned.count,
      @conversations.count
    ]
  end

  def current_page
    params[:page] || 1
  end

  def conversations_base_query
    @conversations.includes(
      :taggings, :team, :contact_inbox, { assignee: { avatar_attachment: [:blob] } }, { contact: { avatar_attachment: [:blob] } }
    ).preload(inbox: :channel, ai_assignee: { avatar_attachment: [:blob] })
  end

  def conversations
    @conversations = conversations_base_query
    @conversations = Conversations::SortService.apply(@conversations, params[:sort_by], stable: params[:whatsapp_scope].present?)

    if params[:updated_within].present?
      @conversations.where('conversations.updated_at > ?', Time.zone.now - params[:updated_within].to_i.seconds)
    else
      @conversations.page(current_page).per(ENV.fetch('CONVERSATION_RESULTS_PER_PAGE', '25').to_i)
    end
  end
end
ConversationFinder.prepend_mod_with('ConversationFinder')
