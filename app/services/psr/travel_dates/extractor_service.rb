class Psr::TravelDates::ExtractorService
  DEFAULT_LIMIT = 300
  AUTO_LIMIT = 12
  MAX_CHARS = 48_000
  HEAD_MESSAGE_LIMIT = 20
  HEAD_MAX_CHARS = 6_000
  TIME_ZONE = 'America/Bahia'.freeze
  FEATURE = 'travel_dates'.freeze
  MAX_INTERESTS = 10
  MAX_INTEREST_LENGTH = 80
  MAX_EVIDENCE_LENGTH = 400

  SYSTEM_PROMPT = <<~PROMPT.freeze
    Você extrai datas exatas de viagem e interesses de clientes da Porto Seguro Roteiros (Porto Seguro, Bahia, fuso America/Bahia UTC-3).
    Use a data de referência e os timestamps das mensagens para resolver datas relativas (ex.: "sexta que vem", "amanhã", "fico 7 dias").
    Regras obrigatórias:
    - Preencha data_de_chegada e fim_da_viagem em YYYY-MM-DD APENAS com dia exato explícito ou calculável (ex.: chegada + dias/noites).
    - NUNCA chute um dia quando citarem apenas mês ou período vago (ex.: "em janeiro", "nas férias", "no carnaval" sem dia): retorne "".
    - Respeite sempre fim_da_viagem >= data_de_chegada. Se houver remarcação na conversa, use as datas mais recentes confirmadas.
    - Considere transcrições de áudio ([Voice Message]) como falas reais do cliente.
    - Defina confidence como "high" quando as datas preenchidas forem explícitas ou calculáveis (mesmo informando só chegada ou só saída).
    - Use confidence "medium" apenas quando as datas forem inferidas ou incertas, e "low" quando estiver incerto ou sem datas exatas.
    - Preencha evidence com justificativa curta em português e interests com tags curtas (passeios, perfil do grupo, hospedagem ou necessidades).
  PROMPT

  def initialize(conversation:, limit: DEFAULT_LIMIT, client: nil)
    @conversation = conversation
    @account = conversation.account
    @contact = conversation.contact
    @limit = limit
    @client = client
  end

  def call
    ai_client = resolve_client
    raise Psr::Ai::Client::NotConfiguredError, 'No AI provider configured for travel_dates' unless ai_client.configured?

    entries = fetch_transcript_entries
    return empty_result if entries.empty?

    response = ai_client.chat(
      system: SYSTEM_PROMPT,
      schema: Psr::TravelDates::ExtractionSchema,
      messages: [{ role: 'user', content: build_user_prompt(entries) }]
    )

    normalize_result(response)
  end

  private

  def resolve_client
    @client || Psr::Ai::Client.for(account: @account, feature: FEATURE)
  end

  def fetch_transcript_entries
    Psr::Ai::MessageContent.transcript_entries(
      @conversation,
      limit: @limit,
      max_chars: MAX_CHARS,
      preserve_head: @limit >= DEFAULT_LIMIT,
      head_limit: HEAD_MESSAGE_LIMIT,
      head_max_chars: HEAD_MAX_CHARS,
      time_zone: TIME_ZONE
    )
  end

  def build_user_prompt(entries)
    reference_date = Time.current.in_time_zone(TIME_ZONE).strftime('%Y-%m-%d (%A)')
    existing = Psr::TravelDates::DateNormalizer.contact_dates(@contact)
    transcript = entries.map { |entry| "[#{entry[:created_at]}] #{entry[:sender]}: #{entry[:content]}" }.join("\n")

    <<~TEXT
      Data atual de referência (America/Bahia): #{reference_date}
      Datas atuais cadastradas no contato:
      - data_de_chegada: #{existing[Psr::TravelDates::DateNormalizer::START_KEY] || 'não informada'}
      - fim_da_viagem: #{existing[Psr::TravelDates::DateNormalizer::END_KEY] || 'não informada'}

      Transcrição da conversa (mais antiga para mais recente):
      #{transcript}
    TEXT
  end

  def normalize_result(response)
    payload = parse_payload(response[:content])
    normalized = Psr::TravelDates::DateNormalizer.normalize_pair(
      data_de_chegada: payload['data_de_chegada'],
      fim_da_viagem: payload['fim_da_viagem']
    )
    start_iso = normalized[:data_de_chegada]&.iso8601
    end_iso = normalized[:fim_da_viagem]&.iso8601

    build_result_hash(payload, normalized, start_iso, end_iso, response)
  end

  def build_result_hash(payload, normalized, start_iso, end_iso, response)
    has_dates = start_iso.present? || end_iso.present?
    confidence = normalize_confidence(payload['confidence'], coherent: normalized[:coherent], has_dates: has_dates)

    {
      data_de_chegada: start_iso,
      fim_da_viagem: end_iso,
      confidence: confidence,
      evidence: normalize_evidence(payload['evidence']),
      interests: normalize_interests(payload['interests']),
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

  def normalize_confidence(raw, coherent:, has_dates:)
    return 'low' unless coherent && has_dates

    candidate = raw.to_s.strip.downcase
    Psr::TravelDates::ExtractionSchema::CONFIDENCE_LEVELS.include?(candidate) ? candidate : 'low'
  end

  def normalize_evidence(raw)
    raw.to_s.strip.truncate(MAX_EVIDENCE_LENGTH).presence
  end

  def normalize_interests(raw)
    Array(raw)
      .filter_map { |item| item.to_s.strip.truncate(MAX_INTEREST_LENGTH).presence }
      .uniq(&:downcase)
      .first(MAX_INTERESTS)
  end

  def empty_result
    {
      data_de_chegada: nil,
      fim_da_viagem: nil,
      confidence: 'low',
      evidence: nil,
      interests: [],
      provider_id: nil,
      model: nil,
      usage: {}
    }
  end
end
