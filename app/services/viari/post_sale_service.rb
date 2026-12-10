class Viari::PostSaleService
  STAGE_LABELS = {
    'd_menos_7' => { title: 'viari-pos-d7', color: '#0EA5E9' },
    'd_menos_1' => { title: 'viari-pos-d1', color: '#F59E0B' },
    'hoje_vai' => { title: 'viari-pos-hoje-vai', color: '#10B981' },
    'hoje_foi' => { title: 'viari-pos-hoje-foi', color: '#14B8A6' },
    'd_mais_2' => { title: 'viari-pos-d2', color: '#8B5CF6' }
  }.freeze

  ALL_POST_SALE_LABELS = STAGE_LABELS.values.map { |v| v[:title] }.freeze

  def initialize(account:, user:, configuration:, viari_actor:, tenant_id:)
    @account = account
    @user = user
    @configuration = configuration
    @viari_actor = viari_actor
    @tenant_id = tenant_id
    @client = Viari::Client.new(configuration, viari_actor)
  end

  def fetch_funnel(data_base: nil, sync_labels: false)
    params = {}
    params[:data] = data_base if data_base.present?

    status, result = @client.get('pos_venda_funil', params)
    return [status, result] unless result['ok']

    data = result.fetch('data')
    cards = Array(data['cards'])
    contacts_by_customer = resolve_contacts(cards)
    conversations_by_contact = resolve_conversations(contacts_by_customer.values.uniq)

    synced_count = 0
    enriched_cards = cards.map do |card|
      contact = contacts_by_customer[card['clienteId']]
      conversation = contact ? conversations_by_contact[contact.id] : nil

      if sync_labels && conversation
        synced_count += 1 if apply_stage_label(conversation, card['etapa'])
      end

      card.merge('chatwoot' => serialize_conversation(contact, conversation))
    end

    [200, {
      'ok' => true,
      'data' => data.merge(
        'cards' => enriched_cards,
        'stageLabels' => STAGE_LABELS.transform_values { |v| v[:title] },
        'syncedLabelsCount' => synced_count
      )
    }]
  end

  def mark_stage(reserva_id:, etapa:, status:, observacoes: nil, conversation_id: nil, contact_id: nil, mensagem_enviada: false)
    payload = {
      reservaId: reserva_id,
      etapa: etapa,
      status: status,
      observacoes: observacoes,
      chatwootConversationId: conversation_id,
      chatwootContactId: contact_id,
      mensagemEnviada: mensagem_enviada
    }.compact

    @client.post('pos_venda_marcar', { dados: payload }, SecureRandom.uuid)
  end

  def send_manual_message(conversation:, content:, private_note: false, reserva_id:, etapa:, observacoes: nil)
    message = Messages::MessageBuilder.new(
      @user,
      conversation,
      ActionController::Parameters.new(
        content: content.to_s.strip,
        message_type: 'outgoing',
        private: ActiveModel::Type::Boolean.new.cast(private_note)
      )
    ).perform

    mark_result = nil
    unless ActiveModel::Type::Boolean.new.cast(private_note)
      _, mark_response = mark_stage(
        reserva_id: reserva_id,
        etapa: etapa,
        status: 'contatado',
        observacoes: observacoes,
        conversation_id: conversation.display_id,
        contact_id: conversation.contact_id,
        mensagem_enviada: true
      )
      mark_result = mark_response['data'] if mark_response.is_a?(Hash) && mark_response['ok']
    end

    {
      message_id: message.id,
      created_at: message.created_at.iso8601,
      mark: mark_result
    }
  end

  private

  def resolve_contacts(cards)
    customer_ids = cards.filter_map { |c| c['clienteId'].presence }.uniq
    return {} if customer_ids.empty?

    scope = @configuration.binding_scope(@tenant_id)
    links = Viari::ContactLink
            .joins(:contact)
            .where(integration_scope: scope, customer_id: customer_ids, contacts: { account_id: @account.id })
            .includes(:contact)

    mapping = {}
    links.each { |link| mapping[link.customer_id] = link.contact }

    unmatched_cards = cards.reject { |c| mapping.key?(c['clienteId']) }
    return mapping if unmatched_cards.empty?

    phone_candidates_by_customer = {}
    all_candidates = []
    unmatched_cards.each do |card|
      cid = card['clienteId']
      next if phone_candidates_by_customer.key?(cid)

      candidates = normalize_br_phone_candidates(card['clienteTelefone'])
      next if candidates.empty?

      phone_candidates_by_customer[cid] = candidates
      all_candidates.concat(candidates)
    end

    return mapping if all_candidates.empty?

    contacts = @account.contacts.where(phone_number: all_candidates.uniq).to_a
    contacts_by_phone = contacts.index_by(&:phone_number)

    phone_candidates_by_customer.each do |cid, candidates|
      matched = candidates.lazy.map { |p| contacts_by_phone[p] }.find(&:present?)
      mapping[cid] = matched if matched
    end

    mapping
  end

  def normalize_br_phone_candidates(phone)
    digits = phone.to_s.gsub(/\D/, '')
    return [] if digits.length < 8

    candidates = []
    if digits.start_with?('55') && [12, 13].include?(digits.length)
      candidates << "+#{digits}"
      if digits.length == 13 && digits[4] == '9'
        candidates << "+#{digits[0, 4]}#{digits[5..]}"
      elsif digits.length == 12
        candidates << "+#{digits[0, 4]}9#{digits[4..]}"
      end
    elsif [10, 11].include?(digits.length)
      candidates << "+55#{digits}"
      if digits.length == 11 && digits[2] == '9'
        candidates << "+55#{digits[0, 2]}#{digits[3..]}"
      elsif digits.length == 10
        candidates << "+55#{digits[0, 2]}9#{digits[2..]}"
      end
    else
      candidates << "+#{digits}"
    end
    candidates.uniq
  end

  def resolve_conversations(contacts)
    contact_ids = contacts.map(&:id)
    return {} if contact_ids.empty?

    convs = @account.conversations
                    .where(contact_id: contact_ids)
                    .includes(:assignee, :taggings)
                    .order(last_activity_at: :desc)
                    .to_a

    priority = { 'open' => 0, 'pending' => 1, 'snoozed' => 2, 'resolved' => 3 }
    convs.group_by(&:contact_id).transform_values do |list|
      list.min_by { |c| [priority.fetch(c.status.to_s, 4), -(c.last_activity_at&.to_i || 0)] }
    end
  end

  def serialize_conversation(contact, conversation)
    return nil unless contact && conversation

    last_msg = conversation.messages
                           .where(private: false)
                           .where.not(message_type: :activity)
                           .order(created_at: :desc)
                           .first

    ref_time = last_msg&.created_at || conversation.last_activity_at
    horas_sem_interacao = ref_time ? ((Time.current - ref_time) / 3600.0).round(1) : nil
    last_type = last_msg&.message_type&.to_s
    aguardando_equipe = last_type == 'incoming' && %w[open pending].include?(conversation.status.to_s)

    {
      'contactId' => contact.id,
      'conversationId' => conversation.display_id,
      'internalConversationId' => conversation.id,
      'status' => conversation.status.to_s,
      'assigneeName' => conversation.assignee&.name,
      'lastActivityAt' => conversation.last_activity_at&.iso8601,
      'lastMessageAt' => last_msg&.created_at&.iso8601,
      'lastMessageType' => last_type,
      'lastMessageContent' => last_msg&.content.to_s.truncate(200).presence,
      'horasSemInteracao' => horas_sem_interacao,
      'aguardandoRespostaEquipe' => aguardando_equipe,
      'labels' => conversation.cached_label_list_array
    }
  end

  def apply_stage_label(conversation, etapa)
    spec = STAGE_LABELS[etapa.to_s]
    return false unless spec

    ensure_account_label(spec[:title], spec[:color])
    current = conversation.label_list
    desired = (current - ALL_POST_SALE_LABELS) | [spec[:title]]
    return false if desired.sort == current.sort

    conversation.update_labels(desired)
    true
  rescue StandardError => e
    Rails.logger.warn("Viari::PostSaleService label sync failed for conversation #{conversation.id}: #{e.message}")
    false
  end

  def ensure_account_label(title, color)
    return if @account.labels.exists?(title: title)

    @account.labels.create!(title: title, color: color, show_on_sidebar: true)
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    nil
  end
end
