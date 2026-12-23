class Conversations::ForwardTargets
  LIMIT = 15
  BATCH_SIZE = 15

  def initialize(source, user)
    @source = source
    @user = user
    @account = source.account
    @can_view_phone = Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
  end

  def search(query)
    return [] if hidden_phone_query?(query)

    seen_contacts = Set.new
    results = []
    each_search_candidate(search_scope(candidates, query)) do |conversation|
      next unless Conversations::ForwardBinding.valid?(conversation)
      next unless seen_contacts.add?(conversation.contact_id)

      result = search_result(conversation, query)
      next unless result

      results << result
      break if results.length >= LIMIT
    end
    results
  end

  def new_targets(query)
    return [] unless new_conversations_enabled?
    return [] if hidden_phone_query?(query)

    seen_contacts = Set.new
    results = []
    each_unused_binding(search_scope(unused_bindings, query)) do |binding|
      next unless reachable?(binding)
      next unless seen_contacts.add?(binding.contact_id)

      result = new_target_result(binding, query)
      next unless result

      results << result
      break if results.length >= LIMIT
    end
    results
  end

  def start!(target)
    raise ActiveRecord::RecordNotFound unless new_conversations_enabled?

    binding = unused_bindings.lock.find_by!(id: target[:contact_inbox_id], contact_id: target[:contact_id])
    raise ActiveRecord::RecordNotFound unless reachable?(binding)
    raise ActiveRecord::RecordNotFound if @source.inbox.conversations.exists?(contact_id: binding.contact_id)

    jid = canonical_jid(binding)
    raise ActiveRecord::RecordNotFound unless jid
    raise ActiveRecord::RecordNotFound if jid_conflict_in_inbox?(jid)

    ConversationBuilder.new(
      params: { assignee_id: @user.id },
      contact_inbox: binding,
      user: @user,
      trusted_whatsapp_jid: jid
    ).perform
  end

  private

  def each_search_candidate(scope, &)
    cursor = nil
    loop do
      relation = cursor ? after_search_cursor(scope, cursor) : scope
      batch = relation.order(Conversation.arel_table[:last_activity_at].desc, Conversation.arel_table[:id].desc)
                      .limit(BATCH_SIZE)
                      .preload(:contact, :contact_inbox, :inbox).to_a
      break if batch.empty?

      batch.each(&)
      break if batch.length < BATCH_SIZE

      cursor = [batch.last.last_activity_at, batch.last.id]
    end
  end

  def each_unused_binding(scope, &)
    cursor_id = nil
    loop do
      relation = cursor_id ? scope.where(ContactInbox.arel_table[:id].gt(cursor_id)) : scope
      batch = relation.order(ContactInbox.arel_table[:id]).limit(BATCH_SIZE).preload(:contact).to_a
      break if batch.empty?

      batch.each(&)
      break if batch.length < BATCH_SIZE

      cursor_id = batch.last.id
    end
  end

  def search_result(conversation, query)
    contact = conversation.contact
    name = display_name(contact)
    return unless matches_query?(name, query)

    {
      id: conversation.display_id,
      contact_id: contact.id,
      name: name,
      group: Ryze::GroupConversations.group?(conversation)
    }
  end

  def new_target_result(binding, query)
    contact = binding.contact
    name = display_name(contact)
    return unless matches_query?(name, query)

    {
      contact_inbox_id: binding.id,
      contact_id: contact.id,
      name: name,
      group: Ryze::GroupConversations.group_jid?(binding.source_id)
    }
  end

  def new_conversations_enabled?
    inbox = @source.inbox
    return false if Conversations::AssignmentAccess.enabled?(inbox) && !inbox.inbox_members.exists?(user_id: @user.id)

    Ryze::HistoryBinding.direct_inbox?(inbox) || Ryze::GroupConversations.enabled_inbox?(inbox)
  end

  def unused_bindings
    @source.inbox.contact_inboxes.joins(:contact).where(contacts: { account_id: @account.id, blocked: false })
           .where.not(contact_id: @source.inbox.conversations.select(:contact_id))
           .where(ContactInbox.arel_table[:source_id].eq(Contact.arel_table[:identifier]))
  end

  def reachable?(binding)
    source_id = binding.source_id
    return Ryze::GroupConversations.enabled_inbox?(@source.inbox) if Ryze::GroupConversations.group_jid?(source_id)

    Ryze::HistoryBinding.direct_inbox?(@source.inbox) && source_id.is_a?(String) &&
      Ryze::OutgoingEditEligibility::DIRECT_JID.match?(source_id)
  end

  def canonical_jid(binding)
    source_id = binding.source_id
    return source_id if source_id.is_a?(String) &&
                        (Ryze::OutgoingEditEligibility::DIRECT_JID.match?(source_id) ||
                         Ryze::GroupConversations.group_jid?(source_id))

    nil
  end

  def jid_conflict_in_inbox?(jid)
    candidates = Ryze::WhatsappJid.expand_candidates(jid)
    @source.inbox.conversations.where(account_id: @account.id).where(Ryze::WhatsappJid.in_condition(candidates)).exists?
  end

  def candidates
    scope = @account.conversations.where(inbox_id: @source.inbox_id).where.not(contact_id: @source.contact_id)
    visible = Conversations::PermissionFilterService.new(scope, @user, @account).perform
    eligible = visible.joins(:contact).where(contacts: { blocked: false, account_id: @account.id })
    return eligible unless Ryze::HistoryBinding.direct_inbox?(@source.inbox)

    with_ryze_identifier(eligible)
  end

  def with_ryze_identifier(scope)
    group_binding = ContactInbox.arel_table[:source_id].matches('%@g.us')
    scope.joins(:contact_inbox).where(Ryze::WhatsappJid.present_condition.or(group_binding))
  end

  def hidden_phone_query?(query)
    !@can_view_phone && Contacts::PiiRedactor.phone_like_string?(query)
  end

  def search_scope(scope, query)
    pattern = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    name_match = Contact.arel_table[:name].matches(pattern)
    return scope.where(name_match) if @can_view_phone

    scope.where(name_match.or(redacted_name_predicate.matches(pattern)))
  end

  def redacted_name_predicate
    id_text = Arel::Nodes::NamedFunction.new(
      'CAST', [Arel::Nodes::Grouping.new(Contact.arel_table[:id]).as('text')]
    )
    Arel::Nodes::NamedFunction.new('CONCAT', [Arel::Nodes.build_quoted('Contato #'), id_text])
  end

  def after_search_cursor(scope, cursor)
    table = Conversation.arel_table
    last_activity_at, id = cursor
    scope.where(
      table[:last_activity_at].lt(last_activity_at)
           .or(table[:last_activity_at].eq(last_activity_at).and(table[:id].lt(id)))
    )
  end

  def matches_query?(name, query)
    name.to_s.downcase.include?(query.downcase)
  end

  def display_name(contact)
    return contact.name if @can_view_phone

    Contacts::PiiRedactor.safe_name(contact.name, contact_id: contact.id, phone_number: contact.phone_number)
  end
end
