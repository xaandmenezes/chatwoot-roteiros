class Viari::CommercialEventSync
  EVENTS = %w[orcamento reserva os pagamento].freeze
  DEFAULT_TAGS = {
    'orcamento' => 'viari-orcamento',
    'reserva' => 'viari-reserva',
    'os' => 'viari-os',
    'pagamento' => 'viari-pagamento'
  }.freeze
  DEFAULT_COLORS = {
    'orcamento' => '#F59E0B',
    'reserva' => '#3B82F6',
    'os' => '#6366F1',
    'pagamento' => '#10B981'
  }.freeze

  def self.audit_for(conversation)
    events = conversation.custom_attributes&.dig('viari_events')
    return [] unless events.is_a?(Hash)

    EVENTS.filter_map do |key|
      entry = events[key]
      next unless entry.is_a?(Hash)

      entry.merge('event' => key)
    end
  end

  def self.resolved_tags(account)
    configured = Viari::Settings.new(account).event_tags
    stages_by_role = account.psr_funnel_stages.active.ordered.index_by(&:role)
    {
      'orcamento' => configured['orcamento'].presence || stages_by_role['open_quote']&.label_titles&.first || DEFAULT_TAGS['orcamento'],
      'reserva' => configured['reserva'].presence || DEFAULT_TAGS['reserva'],
      'os' => configured['os'].presence || DEFAULT_TAGS['os'],
      'pagamento' => configured['pagamento'].presence || stages_by_role['converted']&.label_titles&.first || DEFAULT_TAGS['pagamento']
    }
  end

  def initialize(conversation, user:, viari_actor:)
    @conversation = conversation
    @account = conversation.account
    @user = user
    @viari_actor = viari_actor
  end

  def sync_from_summary(negociacoes)
    list = Array(negociacoes)
    return if list.empty?

    detected = detect_events(list)
    return if detected.empty?

    latest_event = EVENTS.reverse.find { |key| detected.key?(key) }
    detected.each do |event_key, details|
      record_event(event_key, details, apply_label: event_key == latest_event)
    end
  end

  def sync_command(action, result_data)
    event_key = case action
                when 'orcamento_criar' then 'orcamento'
                when 'orcamento_converter' then 'os'
                when 'pagamento_registrar' then 'pagamento'
                end
    return unless event_key

    record_event(event_key, {
                   record_id: result_data['id'] || result_data['orcamentoId'] || result_data['grupoId'],
                   codigo: result_data['codigo'],
                   record_created_at: Time.current.iso8601
                 }, apply_label: true)
  end

  private

  def detect_events(list)
    detected = {}
    quote = list.find { |n| n['tipo'] == 'orcamento' }
    detected['orcamento'] = extract_details(quote) if quote

    reservation = list.find { |n| n['tipo'] == 'reserva' || Array(n['reservaIds']).any? }
    detected['reserva'] = extract_details(reservation) if reservation

    order = list.find { |n| n['tipo'] == 'os' || Array(n['grupoIds']).any? }
    detected['os'] = extract_details(order) if order

    paid = list.find do |n|
      n.dig('financeiro', 'pago').to_f.positive? || n.dig('gerencial', 'pagamentosAprovadosCount').to_i.positive?
    end
    detected['pagamento'] = extract_details(paid) if paid
    detected
  end

  def extract_details(negotiation)
    gerencial = negotiation['gerencial'].is_a?(Hash) ? negotiation['gerencial'] : {}
    {
      record_id: negotiation['id'],
      codigo: negotiation['codigo'],
      vendedor_nome: gerencial['vendedorNome'],
      vendedor_id: gerencial['vendedorId'],
      record_created_at: gerencial['criadoEm']
    }
  end

  def record_event(event_key, details, apply_label: true)
    tags_map = self.class.resolved_tags(@account)
    tag = tags_map[event_key]
    return if tag.blank?

    now = Time.current
    if apply_label
      ensure_account_label(tag, event_key)
      other_viari_tags = tags_map.except(event_key).values.compact_blank - [tag]
      desired_labels = (@conversation.label_list - other_viari_tags) | [tag]
      @conversation.update_labels(desired_labels) if desired_labels != @conversation.label_list
    end

    persist_audit_entry(event_key, tag, now, details)
    record_funnel_transition(event_key, tag, now, details, close_previous: apply_label)
  rescue StandardError => e
    Rails.logger.warn("Viari::CommercialEventSync failed for conversation #{@conversation.id} (#{event_key}): #{e.message}")
  end

  def ensure_account_label(title, event_key)
    return if @account.labels.exists?(title: title)

    @account.labels.create!(
      title: title,
      color: DEFAULT_COLORS.fetch(event_key, '#6366F1'),
      show_on_sidebar: true
    )
  rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
    nil
  end

  def persist_audit_entry(event_key, tag, now, details)
    attrs = (@conversation.custom_attributes || {}).deep_dup
    events = attrs['viari_events'].is_a?(Hash) ? attrs['viari_events'] : {}
    existing = events[event_key].is_a?(Hash) ? events[event_key] : nil

    entry = {
      'tag' => tag,
      'applied_at' => existing&.dig('applied_at') || now.iso8601,
      'record_created_at' => details[:record_created_at] || existing&.dig('record_created_at'),
      'actor_user_id' => existing&.dig('actor_user_id') || @user.id,
      'actor_name' => existing&.dig('actor_name') || @user.name,
      'viari_actor_id' => existing&.dig('viari_actor_id') || @viari_actor,
      'vendedor_nome' => details[:vendedor_nome] || existing&.dig('vendedor_nome'),
      'record_id' => details[:record_id] || existing&.dig('record_id'),
      'codigo' => details[:codigo] || existing&.dig('codigo')
    }.compact

    return if existing == entry

    events[event_key] = entry
    attrs['viari_events'] = events
    @conversation.update!(custom_attributes: attrs)
  end

  def record_funnel_transition(event_key, tag, now, details, close_previous: false)
    stage = matching_stage(event_key, tag)
    return unless stage

    if close_previous
      @conversation.psr_stage_transitions.active.where(source: 'viari').where.not(stage_id: stage.id).update_all(exited_at: now)
    end

    Psr::StageTransitionRecorder.record_external(
      conversation: @conversation,
      stage: stage,
      source: 'viari',
      entered_at: now,
      metadata: {
        event: event_key,
        trigger_label: tag,
        actor_user_id: @user.id,
        actor_name: @user.name,
        viari_actor_id: @viari_actor,
        vendedor_nome: details[:vendedor_nome],
        record_id: details[:record_id],
        codigo: details[:codigo]
      }.compact
    )
  end

  def matching_stage(event_key, tag)
    stages = @account.psr_funnel_stages.active.ordered.to_a
    by_label = stages.find { |s| s.label_titles.include?(tag.downcase) }
    return by_label if by_label

    role = case event_key
           when 'orcamento' then 'open_quote'
           when 'pagamento' then 'converted'
           end
    stages.find { |s| s.role == role } if role
  end
end
