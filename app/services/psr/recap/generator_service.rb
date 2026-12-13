class Psr::Recap::GeneratorService
  FEATURE = 'recap'.freeze
  TIME_ZONE = 'America/Bahia'.freeze
  FULL_MESSAGE_LIMIT = 45
  FULL_MAX_CHARS = 18_000
  INCREMENTAL_MESSAGE_LIMIT = 30
  INCREMENTAL_MAX_CHARS = 10_000
  MAX_SUMMARY_LENGTH = 500
  SENDER_LABELS = { 'User' => 'Support Agent', 'Contact' => 'User' }.freeze

  SYSTEM_PROMPT = <<~PROMPT.freeze
    Você gera um Recap comercial curto em português do Brasil para consultores da Porto Seguro Roteiros (Porto Seguro, Bahia).
    Regras obrigatórias:
    - Escreva 2 a 4 frases curtas em texto corrido (máx. 420 caracteres), sem listas com marcadores, sem títulos e sem markdown.
    - Cubra: (1) interesse (passeios, destinos, perfil do grupo), (2) datas da viagem se citadas, (3) status da negociação e próximo passo.
    - Considere transcrições de áudio ([Voice Message]) como falas reais do cliente ou do consultor.
    - NUNCA inclua números de telefone, WhatsApp, e-mail ou documentos pessoais no Recap.
    - Em modo incremental (Recap anterior + novas mensagens): se não houver mudança relevante, retorne changed: false repetindo o resumo anterior.
    - Se houver novidades relevantes, integre em ordem cronológica priorizando as decisões mais recentes do cliente e retorne changed: true.
  PROMPT

  def initialize(conversation:, recap: nil, mode: :full, client: nil)
    @conversation = conversation
    @account = conversation.account
    @contact = conversation.contact
    @recap = recap
    @mode = resolve_mode(mode)
    @client = client
  end

  def call
    ai_client = @client || Psr::Ai::Client.for(account: @account, feature: FEATURE)
    raise Psr::Ai::Client::NotConfiguredError, 'No AI provider configured for recap' unless ai_client.configured?

    entries = fetch_entries
    return unchanged_result if entries.empty?

    response = ai_client.chat(
      system: SYSTEM_PROMPT,
      schema: Psr::Recap::ResponseSchema,
      messages: [{ role: 'user', content: build_user_prompt(entries) }]
    )

    normalize_result(response, latest_message_id: entries.last[:id])
  end

  private

  def resolve_mode(mode)
    return :incremental if mode.to_sym == :incremental && @recap&.summary_text.present? && @recap.last_message_id.present?

    :full
  end

  def fetch_entries
    return fetch_incremental_entries if @mode == :incremental

    Psr::Ai::MessageContent.transcript_entries(
      @conversation,
      limit: FULL_MESSAGE_LIMIT,
      max_chars: FULL_MAX_CHARS,
      include_private: false,
      time_zone: TIME_ZONE
    )
  end

  def fetch_incremental_entries
    scope = @conversation.messages
                         .where(message_type: Psr::Ai::MessageContent::ELIGIBLE_MESSAGE_TYPES, private: false)
                         .not_forwarded
                         .where(Message.arel_table[:id].gt(@recap.last_message_id))
    messages = Psr::Ai::MessageContent.preload_for(scope).reorder(id: :desc).limit(INCREMENTAL_MESSAGE_LIMIT).to_a
    collect_incremental_entries(messages)
  end

  def collect_incremental_entries(messages)
    selected = []
    remaining = INCREMENTAL_MAX_CHARS

    messages.each do |message|
      break if remaining <= 0

      entry = build_entry(message, remaining)
      next unless entry

      remaining -= entry[:content].length
      selected.prepend(entry)
    end

    selected
  end

  def build_entry(message, limit)
    return if message.deleted

    text = Psr::Ai::MessageContent.text_for(message)
    return if text.blank?

    {
      id: message.id,
      sender: SENDER_LABELS.fetch(message.sender_type, 'Bot'),
      content: text[0, limit],
      created_at: message.created_at.in_time_zone(TIME_ZONE).iso8601
    }
  end

  def build_user_prompt(entries)
    sections = [metadata_section]
    sections << "Recap anterior:\n#{@recap.summary_text}" if @mode == :incremental
    sections << transcript_section(entries)
    if @mode == :incremental
      sections << 'Atualize o Recap anterior somente se as novas mensagens trouxerem mudanças relevantes; caso contrário retorne changed: false.'
    end
    sections.join("\n\n")
  end

  def metadata_section
    now = Time.current.in_time_zone(TIME_ZONE).strftime('%Y-%m-%d %H:%M (%A)')
    labels = @conversation.cached_label_list_array.join(', ').presence || 'nenhuma'

    [
      "Data/hora atual (America/Bahia): #{now}",
      "Etapa do funil: #{funnel_stage_label}",
      "Temperatura do lead: #{lead_temperature}",
      *travel_date_lines,
      "Etiquetas: #{labels}",
      "Cliente: #{safe_contact_name}"
    ].join("\n")
  end

  def funnel_stage_label
    @conversation.psr_funnel_stage&.name.presence || 'não definida'
  end

  def travel_date_lines
    dates = Psr::TravelDates::DateNormalizer.contact_dates(@contact)
    [
      "Data de chegada: #{dates[Psr::TravelDates::DateNormalizer::START_KEY] || 'não informada'}",
      "Fim da viagem: #{dates[Psr::TravelDates::DateNormalizer::END_KEY] || 'não informada'}"
    ]
  end

  def lead_temperature
    attrs = @conversation.custom_attributes
    return 'não definida' unless attrs.is_a?(Hash)

    attrs[Psr::CommercialSetupService::TEMPERATURE_ATTRIBUTE_KEY].to_s.strip.presence || 'não definida'
  end

  def safe_contact_name
    return 'não identificado' unless @contact

    Contacts::PiiRedactor.safe_name(@contact.name, contact_id: @contact.id, phone_number: @contact.phone_number).presence || 'não identificado'
  end

  def transcript_section(entries)
    header = @mode == :incremental ? 'Novas mensagens desde o último Recap:' : 'Mensagens recentes da conversa:'
    formatted = entries.map { |entry| "[#{entry[:created_at]}] #{entry[:sender]}: #{entry[:content]}" }.join("\n")
    "#{header}\n#{formatted}"
  end

  def normalize_result(response, latest_message_id:)
    payload = parse_payload(response[:content])
    summary = payload['summary'].to_s.strip.truncate(MAX_SUMMARY_LENGTH).presence
    previous_summary = @recap&.summary_text

    {
      changed: summary.present? ? resolve_changed(payload, summary) : false,
      summary: summary || previous_summary,
      latest_message_id: [latest_message_id, @recap&.last_message_id].compact.max,
      mode: @mode,
      provider_id: response[:provider_id],
      model: response[:model],
      usage: response[:usage] || {}
    }
  end

  def parse_payload(raw_content)
    return raw_content.stringify_keys if raw_content.is_a?(Hash)
    return {} unless raw_content.is_a?(String)

    cleaned = raw_content.strip.sub(/\A```(?:json)?\s*/i, '').sub(/\s*```\z/, '')
    parsed = JSON.parse(cleaned)
    parsed.is_a?(Hash) ? parsed.stringify_keys : {}
  rescue JSON::ParserError
    {}
  end

  def resolve_changed(payload, summary)
    return summary.present? if @mode == :full && @recap&.summary_text.blank?
    return ActiveModel::Type::Boolean.new.cast(payload['changed']) == true if payload.key?('changed')

    summary.present?
  end

  def unchanged_result
    {
      changed: false,
      summary: @recap&.summary_text,
      latest_message_id: @recap&.last_message_id,
      mode: @mode,
      provider_id: nil,
      model: nil,
      usage: {}
    }
  end
end
