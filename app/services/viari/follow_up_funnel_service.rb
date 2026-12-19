class Viari::FollowUpFunnelService
  DEFAULT_EXCLUDED_PATTERNS = %w[pago pagamento].freeze

  def initialize(account:, user:)
    @account = account
    @user = user
    @query = Viari::FollowUpQuery.new(account: account, user: user)
  end

  def fetch(filters = {})
    reference_time = Time.current
    convs, total_matching = @query.call(filters, reference_time: reference_time)
    last_msgs = latest_messages_by_conversation(convs, outgoing_only: false)
    last_team_msgs = latest_messages_by_conversation(convs, outgoing_only: true)
    cards = build_cards(convs, last_msgs, last_team_msgs, filters, reference_time)
    total = total_matching <= Viari::FollowUpQuery::MAX_CONVERSATIONS ? cards.size : total_matching

    { 'cards' => cards, 'totalMatching' => total, 'meta' => account_metadata }
  end

  def conversation_preview(conversation)
    messages = conversation.messages
                           .includes(:sender, :attachments)
                           .reorder(created_at: :desc)
                           .limit(35)
                           .to_a
                           .reverse

    can_view = can_view_contact_phone?
    contact = conversation.contact
    {
      'conversationId' => conversation.display_id,
      'status' => conversation.status.to_s,
      'contactName' => safe_contact_name(contact, can_view),
      'contactPhone' => can_view ? contact&.phone_number : nil,
      'phoneHidden' => !can_view && contact&.phone_number.present?,
      'labels' => conversation.cached_label_list_array,
      'messages' => messages.map { |m| serialize_message(m) }
    }
  end

  def send_manual_message(conversation:, content:, private_note: false)
    params = ActionController::Parameters.new(
      content: content.to_s.strip,
      message_type: 'outgoing',
      private: ActiveModel::Type::Boolean.new.cast(private_note)
    )
    msg = Messages::MessageBuilder.new(@user, conversation, params).perform
    { message: serialize_message(msg), message_id: msg.id, created_at: msg.created_at.iso8601 }
  end

  def set_dismissed(conversation:, dismissed:, reason: nil)
    @query.set_dismissed(conversation: conversation, dismissed: dismissed, reason: reason)
  end

  private

  def latest_messages_by_conversation(convs, outgoing_only:)
    ids = convs.map(&:id)
    return {} if ids.empty?

    rel = @account.messages.where(conversation_id: ids, private: false).where.not(message_type: :activity)
    rel = rel.where(message_type: :outgoing) if outgoing_only
    rel.select(Arel.sql('DISTINCT ON (conversation_id) conversation_id, content, message_type, created_at'))
       .reorder(conversation_id: :asc, created_at: :desc)
       .index_by(&:conversation_id)
  end

  def build_cards(convs, last_msgs, last_team_msgs, filters, reference_time)
    opts = {
      min_hours: Viari::FollowUpQuery.resolve_min_hours(filters),
      basis: filters[:basis].presence || 'last_activity',
      direction: filters[:direction].presence || 'all',
      mode: filters[:mode].presence || 'standard',
      reference_time: reference_time
    }
    convs.filter_map { |conv| serialize_card(conv, last_msgs[conv.id], last_team_msgs[conv.id], opts) }
  end

  def serialize_card(conv, last_msg, last_team_msg, opts)
    hours = compute_hours(conv, last_msg, last_team_msg, opts)
    last_type = last_msg&.message_type&.to_s
    return nil if hours[:ref] < opts[:min_hours] || !matches_direction?(opts[:direction], last_type)

    card_base(conv).merge(card_metrics(last_msg, hours, opts[:mode]))
  end

  def compute_hours(conv, last_msg, last_team_msg, opts)
    reference_time = opts[:reference_time]
    activity = hours_since(conv.last_activity_at || last_msg&.created_at, reference_time)
    team = hours_since(last_team_msg&.created_at || conv.last_activity_at, reference_time)
    { activity: activity, team: team, ref: opts[:basis] == 'team_message' ? team : activity }
  end

  def matches_direction?(direction, last_type)
    return last_type == 'incoming' if direction == 'no_team_reply'
    return last_type == 'outgoing' if direction == 'no_customer_reply'

    true
  end

  def card_base(conv)
    contact_fields(conv.contact).merge(
      'conversationId' => conv.display_id, 'internalConversationId' => conv.id,
      'status' => conv.status.to_s, 'inboxId' => conv.inbox_id, 'inboxName' => conv.inbox&.name,
      'teamId' => conv.team_id, 'teamName' => conv.team&.name,
      'assigneeId' => conv.assignee_id, 'assigneeName' => conv.assignee&.name,
      'labels' => conv.cached_label_list_array, 'lastActivityAt' => conv.last_activity_at&.iso8601,
      'dismissed' => ActiveModel::Type::Boolean.new.cast(conv.custom_attributes&.dig('viari_follow_up_dismissed'))
    )
  end

  def contact_fields(contact)
    can_view = can_view_contact_phone?
    {
      'contactName' => safe_contact_name(contact, can_view),
      'contactPhone' => can_view ? contact&.phone_number : nil,
      'phoneHidden' => !can_view && contact&.phone_number.present?,
      'contactEmail' => contact&.email
    }
  end

  def safe_contact_name(contact, can_view)
    name = can_view ? contact&.name : Contacts::PiiRedactor.safe_name(contact&.name, contact_id: contact&.id, phone_number: contact&.phone_number)
    name.presence || 'Sem nome'
  end

  def can_view_contact_phone?
    Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
  end

  def card_metrics(last_msg, hours, mode = 'standard')
    last_type = last_msg&.message_type&.to_s
    days_elapsed = (hours[:ref] / 24.0).floor
    auto_close_days = Psr::StaleLeadLifecycleService.auto_close_days
    {
      'bucket' => bucket_for_hours(hours[:ref], mode), 'horasSemAtividade' => hours[:activity],
      'horasSemMsgEquipe' => hours[:team], 'horasReferencia' => hours[:ref],
      'diasParaEncerrar' => [auto_close_days - days_elapsed, 0].max,
      'ultimaMsgTipo' => last_type, 'ultimaMsgConteudo' => last_msg&.content.to_s.truncate(200).presence,
      'aguardandoEquipe' => last_type == 'incoming'
    }
  end

  def serialize_message(msg)
    {
      'id' => msg.id,
      'content' => msg.content.to_s,
      'messageType' => msg.message_type.to_s,
      'private' => msg.private?,
      'senderName' => msg.sender&.name,
      'attachmentsCount' => msg.attachments.size,
      'createdAt' => msg.created_at.iso8601
    }
  end

  def hours_since(timestamp, reference_time)
    return 0.0 if timestamp.blank?

    [((reference_time - timestamp) / 3600.0).round(1), 0.0].max
  end

  def bucket_for_hours(hours, mode = 'standard')
    if mode == 'inactive_weekly'
      return 'w1' if hours < 336
      return 'w2' if hours < 504

      return 'w2_plus'
    end

    return 'h24_48' if hours < 48
    return 'd2_5' if hours < 120
    return 'd5_7' if hours < 168

    'd7_plus'
  end

  def account_metadata
    labels = @account.labels.order(:title).pluck(:title, :color).map { |t, c| { 'title' => t, 'color' => c } }
    {
      'labels' => labels,
      'defaultExcludedLabels' => default_excluded_titles(labels),
      'agents' => id_name_list(@account.users),
      'inboxes' => id_name_list(@account.inboxes),
      'teams' => id_name_list(@account.teams)
    }
  end

  def default_excluded_titles(labels)
    labels.filter_map do |label|
      label['title'] if DEFAULT_EXCLUDED_PATTERNS.any? { |pat| label['title'].downcase.include?(pat) }
    end
  end

  def id_name_list(relation)
    relation.order(:name).pluck(:id, :name).map { |id, name| { 'id' => id, 'name' => name } }
  end
end
