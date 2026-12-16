class Viari::PostSaleService
  STAGE_LABELS = {
    'd_menos_7' => { title: 'viari-pos-d7', color: '#0EA5E9' },
    'd_menos_1' => { title: 'viari-pos-d1', color: '#F59E0B' },
    'hoje_vai' => { title: 'viari-pos-hoje-vai', color: '#10B981' },
    'hoje_foi' => { title: 'viari-pos-hoje-foi', color: '#14B8A6' },
    'd_mais_2' => { title: 'viari-pos-d2', color: '#8B5CF6' }
  }.freeze

  ALL_POST_SALE_LABELS = STAGE_LABELS.values.pluck(:title).freeze

  def initialize(account:, user:, configuration:, viari_actor:, tenant_id:)
    @account = account
    @user = user
    @client = Viari::Client.new(configuration, viari_actor)
    @matcher = Viari::PostSaleMatcher.new(account: account, configuration: configuration, tenant_id: tenant_id)
  end

  def fetch_funnel(data_base: nil, sync_labels: false)
    status, result = @client.get('pos_venda_funil', data_base.present? ? { data: data_base } : {})
    return [status, result] unless result['ok']

    data = result.fetch('data')
    enriched, synced_count = enrich_cards(Array(data['cards']), sync_labels)
    [200, { 'ok' => true, 'data' => build_funnel_response(data, enriched, synced_count) }]
  end

  def mark_stage(attrs)
    payload = {
      reservaId: attrs[:reserva_id],
      etapa: attrs[:etapa],
      status: attrs[:status],
      observacoes: attrs[:observacoes],
      chatwootConversationId: attrs[:conversation_id],
      chatwootContactId: attrs[:contact_id],
      mensagemEnviada: attrs[:mensagem_enviada]
    }.compact

    @client.post('pos_venda_marcar', { dados: payload }, SecureRandom.uuid)
  end

  def send_manual_message(conversation:, content:, stage_attrs:, private_note: false)
    claim_conversation!(conversation)
    is_private = ActiveModel::Type::Boolean.new.cast(private_note)
    message = create_outgoing_message(conversation, content, is_private)
    mark_result = is_private ? nil : record_sent_stage(conversation, stage_attrs)

    {
      message_id: message.id,
      created_at: message.created_at.iso8601,
      mark: mark_result,
      team_id: conversation.team_id,
      team_name: conversation.team&.name
    }
  end

  def claim_conversation!(conversation)
    raise Pundit::NotAuthorizedError unless user_can_access_inbox?(conversation)

    if Conversations::TeamVisibility.enabled?(conversation.inbox)
      target_team = resolve_post_sale_team(conversation.inbox)
      if target_team.present? && conversation.team_id != target_team.id
        locked_conversation = Conversation.find(conversation.id)
        locked_conversation.with_lock do
          locked_conversation.update!(team: target_team) if locked_conversation.team_id != target_team.id
        end
        conversation.reload
      end
    end

    {
      conversation_id: conversation.display_id,
      team_id: conversation.team_id,
      team_name: conversation.team&.name
    }
  end

  private

  def enrich_cards(cards, sync_labels)
    contacts_map = @matcher.resolve_contacts(cards)
    convs_map = @matcher.resolve_conversations(contacts_map.values.uniq)
    synced_count = 0

    can_view = Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
    enriched = cards.map do |card|
      contact = contacts_map[card['clienteId']]
      conv = contact ? convs_map[contact.id] : nil
      synced_count += 1 if sync_labels && conv && apply_stage_label(conv, card['etapa'])
      build_enriched_card(card, contact, conv, can_view)
    end

    [enriched, synced_count]
  end

  def build_enriched_card(card, contact, conv, can_view)
    sanitized_card = can_view ? card : Contacts::PiiRedactor.redact_viari_payload(card, contact_phone: contact&.phone_number)
    sanitized_card.merge('chatwoot' => @matcher.serialize(contact, conv))
  end

  def build_funnel_response(data, cards, synced_count)
    data.merge(
      'cards' => cards,
      'stageLabels' => STAGE_LABELS.transform_values { |v| v[:title] },
      'syncedLabelsCount' => synced_count
    )
  end

  def create_outgoing_message(conversation, content, is_private)
    params = ActionController::Parameters.new(
      content: content.to_s.strip,
      message_type: 'outgoing',
      private: is_private
    )
    Messages::MessageBuilder.new(@user, conversation, params).perform
  end

  def record_sent_stage(conversation, stage_attrs)
    _, response = mark_stage(
      reserva_id: stage_attrs[:reserva_id],
      etapa: stage_attrs[:etapa],
      status: 'contatado',
      observacoes: stage_attrs[:observacoes],
      conversation_id: conversation.display_id,
      contact_id: conversation.contact_id,
      mensagem_enviada: true
    )
    response['data'] if response.is_a?(Hash) && response['ok']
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

  def user_can_access_inbox?(conversation)
    Conversations::TeamVisibility.administrator?(@account.id, @user) ||
      conversation.inbox.inbox_members.exists?(user_id: @user.id)
  end

  def resolve_post_sale_team(inbox)
    configured_id = Viari::Settings.new(@account).post_sale_team_id
    return @account.teams.find_by(id: configured_id) if configured_id.present?

    user_non_default_teams = @user.teams.where(account_id: @account.id).where.not(id: inbox.default_team_id).to_a
    return user_non_default_teams.first if user_non_default_teams.one?

    manual_teams = @account.teams.where(allow_auto_assign: false).where.not(id: inbox.default_team_id).to_a
    manual_teams.first if manual_teams.one?
  end
end
