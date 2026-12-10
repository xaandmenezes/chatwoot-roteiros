class Viari::FollowUpFunnelService
  DEFAULT_EXCLUDED_PATTERNS = %w[pago pagamento].freeze
  MAX_CONVERSATIONS = 250

  def initialize(account:, user:)
    @account = account
    @user = user
  end

  def fetch(filters = {})
    convs = load_conversations(filters)
    last_msgs = latest_messages_by_conversation(convs, outgoing_only: false)
    last_team_msgs = latest_messages_by_conversation(convs, outgoing_only: true)
    cards = build_cards(convs, last_msgs, last_team_msgs, filters)

    { 'cards' => cards, 'meta' => account_metadata }
  end

  def send_manual_message(conversation:, content:, private_note: false)
    params = ActionController::Parameters.new(
      content: content.to_s.strip,
      message_type: 'outgoing',
      private: ActiveModel::Type::Boolean.new.cast(private_note)
    )
    msg = Messages::MessageBuilder.new(@user, conversation, params).perform
    { message_id: msg.id, created_at: msg.created_at.iso8601 }
  end

  private

  def load_conversations(filters)
    scope = base_conversation_scope(filters)
    scope = apply_date_and_owner_filters(scope, filters)
    convs = scope.includes(:contact, :assignee, :inbox, :taggings)
                 .order(last_activity_at: :asc)
                 .limit(MAX_CONVERSATIONS)
                 .to_a
    filter_by_groups_and_labels(convs, filters)
  end

  def base_conversation_scope(filters)
    status = filters[:status].presence || 'open'
    return @account.conversations if status == 'all'
    return @account.conversations.where(status: [:open, :pending]) if status == 'open_pending'

    @account.conversations.where(status: status)
  end

  def apply_date_and_owner_filters(scope, filters)
    scope = scope.where(inbox_id: filters[:inbox_id]) if filters[:inbox_id].present?
    scope = apply_assignee_filter(scope, filters[:assignee_id])
    cutoff = parse_cutoff_date(filters[:last_activity_before])
    cutoff ? scope.where('conversations.last_activity_at < ?', cutoff) : scope
  end

  def apply_assignee_filter(scope, assignee_id)
    return scope if assignee_id.blank?
    return scope.where(assignee_id: nil) if assignee_id == 'unassigned'

    scope.where(assignee_id: assignee_id)
  end

  def parse_cutoff_date(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)&.beginning_of_day
  rescue ArgumentError
    nil
  end

  def filter_by_groups_and_labels(convs, filters)
    excluded = Array(filters[:excluded_labels]).map { |l| l.to_s.downcase }.compact_blank
    included = Array(filters[:included_labels]).map { |l| l.to_s.downcase }.compact_blank

    convs.reject { |c| skip_conversation?(c, excluded, included) }
  end

  def skip_conversation?(conv, excluded, included)
    return true if Ryze::GroupConversations.group?(conv)

    labels = conv.cached_label_list_array.map(&:downcase)
    return true if excluded.any? && labels.intersect?(excluded)
    return true if included.any? && !labels.intersect?(included)

    false
  end

  def latest_messages_by_conversation(convs, outgoing_only:)
    ids = convs.map(&:id)
    return {} if ids.empty?

    rel = @account.messages.where(conversation_id: ids, private: false).where.not(message_type: :activity)
    rel = rel.where(message_type: :outgoing) if outgoing_only
    rel.select(Arel.sql('DISTINCT ON (conversation_id) conversation_id, content, message_type, created_at'))
       .reorder(conversation_id: :asc, created_at: :desc)
       .index_by(&:conversation_id)
  end

  def build_cards(convs, last_msgs, last_team_msgs, filters)
    opts = {
      min_hours: (filters[:min_hours].presence || 24).to_f,
      basis: filters[:basis].presence || 'team_message',
      direction: filters[:direction].presence || 'all'
    }
    convs.filter_map { |conv| serialize_card(conv, last_msgs[conv.id], last_team_msgs[conv.id], opts) }
  end

  def serialize_card(conv, last_msg, last_team_msg, opts)
    hours = compute_hours(conv, last_msg, last_team_msg, opts[:basis])
    last_type = last_msg&.message_type&.to_s
    return nil if hours[:ref] < opts[:min_hours] || !matches_direction?(opts[:direction], last_type)

    card_base(conv).merge(card_metrics(last_msg, hours[:activity], hours[:team], hours[:ref]))
  end

  def compute_hours(conv, last_msg, last_team_msg, basis)
    activity = hours_since(last_msg&.created_at || conv.last_activity_at)
    team = hours_since(last_team_msg&.created_at || conv.last_activity_at)
    { activity: activity, team: team, ref: basis == 'last_activity' ? activity : team }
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
      'assigneeId' => conv.assignee_id, 'assigneeName' => conv.assignee&.name,
      'labels' => conv.cached_label_list_array, 'lastActivityAt' => conv.last_activity_at&.iso8601
    )
  end

  def contact_fields(contact)
    {
      'contactName' => contact&.name.presence || 'Sem nome',
      'contactPhone' => contact&.phone_number,
      'contactEmail' => contact&.email
    }
  end

  def card_metrics(last_msg, hours_activity, hours_team, ref_hours)
    last_type = last_msg&.message_type&.to_s
    {
      'bucket' => bucket_for_hours(ref_hours), 'horasSemAtividade' => hours_activity,
      'horasSemMsgEquipe' => hours_team, 'horasReferencia' => ref_hours,
      'ultimaMsgTipo' => last_type, 'ultimaMsgConteudo' => last_msg&.content.to_s.truncate(200).presence,
      'aguardandoEquipe' => last_type == 'incoming'
    }
  end

  def hours_since(timestamp)
    return 0.0 if timestamp.blank?

    [((Time.current - timestamp) / 3600.0).round(1), 0.0].max
  end

  def bucket_for_hours(hours)
    return 'h24_48' if hours < 48
    return 'd2_5' if hours < 120
    return 'd5_7' if hours < 168

    'd7_plus'
  end

  def account_metadata
    labels = @account.labels.order(:title).pluck(:title, :color).map { |t, c| { 'title' => t, 'color' => c } }
    default_excluded = labels.filter_map do |l|
      l['title'] if DEFAULT_EXCLUDED_PATTERNS.any? { |pat| l['title'].downcase.include?(pat) }
    end
    {
      'labels' => labels,
      'defaultExcludedLabels' => default_excluded,
      'agents' => @account.users.order(:name).pluck(:id, :name).map { |id, name| { 'id' => id, 'name' => name } },
      'inboxes' => @account.inboxes.order(:name).pluck(:id, :name).map { |id, name| { 'id' => id, 'name' => name } }
    }
  end
end
