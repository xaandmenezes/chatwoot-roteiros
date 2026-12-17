class Viari::PostSaleMatcher
  STATUS_PRIORITY = { 'open' => 0, 'pending' => 1, 'snoozed' => 2, 'resolved' => 3 }.freeze

  def initialize(account:, configuration:, tenant_id:)
    @account = account
    @configuration = configuration
    @tenant_id = tenant_id
  end

  def resolve_contacts(cards)
    customer_ids = cards.filter_map { |c| c['clienteId'].presence }.uniq
    return {} if customer_ids.empty?

    mapping = linked_contacts(customer_ids)
    unmatched = cards.reject { |c| mapping.key?(c['clienteId']) }
    return mapping if unmatched.empty?

    mapping.merge(phone_matched_contacts(unmatched))
  end

  def resolve_conversations(contacts)
    contact_ids = contacts.map(&:id)
    return {} if contact_ids.empty?

    convs = @account.conversations
                    .where(contact_id: contact_ids)
                    .includes(:assignee, :team, :taggings)
                    .order(last_activity_at: :desc)
                    .to_a

    convs.group_by(&:contact_id).transform_values { |list| pick_best_conversation(list) }
  end

  def serialize(contact, conversation)
    return nil unless contact && conversation

    last_msg = latest_public_message(conversation)
    base_conversation_payload(contact, conversation).merge(
      message_metrics(conversation, last_msg)
    )
  end

  private

  def linked_contacts(customer_ids)
    scope = @configuration.binding_scope(@tenant_id)
    Viari::ContactLink
      .joins(:contact)
      .where(integration_scope: scope, customer_id: customer_ids, contacts: { account_id: @account.id })
      .includes(:contact)
      .each_with_object({}) { |link, acc| acc[link.customer_id] = link.contact }
  end

  def phone_matched_contacts(cards)
    candidates_by_cid = build_phone_candidates(cards)
    all_phones = candidates_by_cid.values.flatten.uniq
    return {} if all_phones.empty?

    by_phone = @account.contacts.where(phone_number: all_phones).index_by(&:phone_number)
    candidates_by_cid.each_with_object({}) do |(cid, phones), acc|
      found = phones.find { |p| by_phone.key?(p) }
      acc[cid] = by_phone[found] if found
    end
  end

  def build_phone_candidates(cards)
    cards.each_with_object({}) do |card, acc|
      cid = card['clienteId']
      next if acc.key?(cid)

      phones = br_phone_variants(card['clienteTelefone'])
      acc[cid] = phones if phones.any?
    end
  end

  def br_phone_variants(phone)
    digits = phone.to_s.gsub(/\D/, '')
    return [] if digits.length < 8

    base = digits.start_with?('55') && digits.length >= 12 ? digits : "55#{digits}"
    variants = ["+#{base}"]
    variants << toggle_br_ninth_digit(base)
    variants.compact.uniq
  end

  def toggle_br_ninth_digit(base)
    return "+#{base[0, 4]}#{base[5..]}" if base.length == 13 && base[4] == '9'
    return "+#{base[0, 4]}9#{base[4..]}" if base.length == 12

    nil
  end

  def pick_best_conversation(list)
    list.min_by { |c| [STATUS_PRIORITY.fetch(c.status.to_s, 4), -c.last_activity_at.to_i] }
  end

  def latest_public_message(conversation)
    conversation.messages
                .where(private: false)
                .where.not(message_type: :activity)
                .reorder(created_at: :desc)
                .first
  end

  def base_conversation_payload(contact, conversation)
    {
      'contactId' => contact.id,
      'conversationId' => conversation.display_id,
      'internalConversationId' => conversation.id,
      'status' => conversation.status.to_s,
      'assigneeName' => conversation.assignee&.name,
      'teamId' => conversation.team_id,
      'teamName' => conversation.team&.name,
      'lastActivityAt' => conversation.last_activity_at&.iso8601,
      'labels' => conversation.cached_label_list_array
    }
  end

  def message_metrics(conversation, last_msg)
    ref_time = last_msg&.created_at || conversation.last_activity_at
    last_type = last_msg&.message_type&.to_s
    open_status = %w[open pending].include?(conversation.status.to_s)
    {
      'lastMessageAt' => last_msg&.created_at&.iso8601,
      'lastMessageType' => last_type,
      'lastMessageContent' => last_msg&.content.to_s.truncate(200).presence,
      'horasSemInteracao' => ref_time ? ((Time.current - ref_time) / 3600.0).round(1) : nil,
      'aguardandoRespostaEquipe' => last_type == 'incoming' && open_status
    }
  end
end
