class Psr::Recap::GeneratorService
  FEATURE = 'recap'.freeze
  TIME_ZONE = 'America/Bahia'.freeze
  FULL_MESSAGE_LIMIT = 300
  FULL_MAX_CHARS = 48_000
  FULL_HEAD_MESSAGE_LIMIT = 20
  FULL_HEAD_MAX_CHARS = 6_000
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
    - Extraia também data_de_chegada e fim_da_viagem em YYYY-MM-DD (America/Bahia) APENAS com dia exato explícito ou calculável.
    - Se citarem só mês ou período vago sem dia (ex.: "em julho", "no carnaval"), retorne "" nas datas.
    - Respeite fim_da_viagem >= data_de_chegada e use as datas mais recentes em remarcações.
    - Defina dates_confidence como "high" quando as datas preenchidas forem explícitas ou calculáveis (mesmo informando só chegada ou só saída).
    - Use dates_confidence "medium" apenas para datas inferidas/incertas e "low" sem datas exatas; preencha dates_evidence curta e interests curtas.
  PROMPT

  def initialize(conversation:, recap: nil, mode: :full, client: nil)
    @conversation = conversation
    @account = conversation.account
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

    latest_message_id = entries.reverse_each.find { |entry| entry[:id].present? }&.dig(:id)
    normalize_result(response, latest_message_id: latest_message_id)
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
      preserve_head: true,
      head_limit: FULL_HEAD_MESSAGE_LIMIT,
      head_max_chars: FULL_HEAD_MAX_CHARS,
      include_private: false,
      time_zone: TIME_ZONE
    )
  end

  def fetch_incremental_entries
    scope = Psr::Ai::MessageContent.delta_messages_scope(@conversation, after_message_id: @recap.last_message_id)
    messages = Psr::Ai::MessageContent.preload_for(scope).reorder(created_at: :desc, id: :desc).limit(INCREMENTAL_MESSAGE_LIMIT).to_a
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
    Psr::Recap::PromptBuilder.new(conversation: @conversation, recap: @recap, mode: @mode).build(entries)
  end

  def normalize_result(response, latest_message_id:)
    payload = parse_payload(response[:content])
    summary = payload['summary'].to_s.strip.truncate(MAX_SUMMARY_LENGTH).presence
    previous_summary = @recap&.summary_text

    {
      changed: summary.present? ? resolve_changed(payload, summary) : false,
      summary: summary || previous_summary,
      travel_dates: Psr::TravelDates::PayloadNormalizer.normalize(
        payload,
        confidence_key: 'dates_confidence',
        evidence_key: 'dates_evidence'
      ),
      latest_message_id: resolve_latest_message_id(latest_message_id),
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

  def resolve_latest_message_id(candidate_id)
    previous_id = @recap&.last_message_id
    return previous_id if candidate_id.blank?
    return candidate_id if previous_id.blank? || candidate_id == previous_id

    chronologically_newer_id(candidate_id, previous_id)
  end

  def chronologically_newer_id(candidate_id, previous_id)
    cursors = @conversation.messages.where(id: [candidate_id, previous_id]).pluck(:id, :created_at).to_h
    return candidate_id unless cursors.key?(candidate_id) && cursors.key?(previous_id)

    comparison = [cursors[candidate_id], candidate_id] <=> [cursors[previous_id], previous_id]
    comparison.nil? || comparison >= 0 ? candidate_id : previous_id
  end

  def unchanged_result
    {
      changed: false,
      summary: @recap&.summary_text,
      travel_dates: nil,
      latest_message_id: @recap&.last_message_id,
      mode: @mode,
      provider_id: nil,
      model: nil,
      usage: {}
    }
  end
end
