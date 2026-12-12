class Psr::Copilot::ResponseNormalizer
  MAX_INTERESTS = 10
  MAX_INTEREST_LENGTH = 80
  MAX_EVIDENCE_LENGTH = 400
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY

  def initialize(contact:, is_group: false)
    @contact = contact
    @is_group = is_group
  end

  def normalize(raw_content)
    parsed = parse_structured_hash(raw_content)
    return fallback_result(raw_content) unless parsed

    answer = parsed['answer'].to_s.strip.presence || parsed['suggested_reply'].to_s.strip.presence || ''
    {
      answer: answer,
      actions: build_actions(parsed)
    }
  end

  private

  def parse_structured_hash(raw_content)
    return raw_content.stringify_keys if raw_content.is_a?(Hash)
    return unless raw_content.is_a?(String)

    cleaned = raw_content.strip.sub(/\A```(?:json)?\s*/i, '').sub(/\s*```\z/, '')
    return unless cleaned.start_with?('{')

    decoded = JSON.parse(cleaned)
    decoded.is_a?(Hash) ? decoded.stringify_keys : nil
  rescue JSON::ParserError
    nil
  end

  def fallback_result(raw_content)
    {
      answer: raw_content.to_s.strip,
      actions: {}
    }
  end

  def build_actions(parsed)
    actions = {}
    suggested_reply = parsed['suggested_reply'].to_s.strip.presence
    private_note = parsed['private_note_draft'].to_s.strip.presence
    travel_dates = build_travel_dates_action(parsed)

    actions['suggested_reply'] = suggested_reply if suggested_reply
    actions['private_note_draft'] = private_note if private_note
    actions['travel_dates'] = travel_dates if travel_dates
    actions
  end

  def build_travel_dates_action(parsed)
    return if @is_group

    normalized = Psr::TravelDates::DateNormalizer.normalize_pair(
      data_de_chegada: parsed['suggested_arrival_date'],
      fim_da_viagem: parsed['suggested_departure_date']
    )
    return unless normalized[:coherent]

    arrival = normalized[:data_de_chegada]&.iso8601
    departure = normalized[:fim_da_viagem]&.iso8601
    return if arrival.blank? && departure.blank?

    existing = Psr::TravelDates::DateNormalizer.contact_dates(@contact)
    travel_dates_payload(arrival, departure, existing, parsed)
  end

  def travel_dates_payload(arrival, departure, existing, parsed)
    extracted = { START_KEY => arrival, END_KEY => departure }
    incoherent = incoherent_with_existing?(extracted, existing)
    {
      START_KEY => arrival,
      END_KEY => departure,
      'existing' => existing,
      'conflict' => conflicting_dates?(extracted, existing) || incoherent,
      'incoherent_with_existing' => incoherent,
      'evidence' => parsed['travel_dates_evidence'].to_s.strip.truncate(MAX_EVIDENCE_LENGTH).presence,
      'interests' => normalize_interests(parsed['interests'])
    }.compact
  end

  def incoherent_with_existing?(extracted, existing)
    merged = existing.merge(extracted.compact)
    !Psr::TravelDates::DateNormalizer.coherent_pair?(merged[START_KEY], merged[END_KEY])
  end

  def conflicting_dates?(extracted, existing)
    [START_KEY, END_KEY].any? do |key|
      extracted[key].present? && existing[key].present? && extracted[key] != existing[key]
    end
  end

  def normalize_interests(raw)
    Array(raw)
      .filter_map { |item| item.to_s.strip.truncate(MAX_INTEREST_LENGTH).presence }
      .uniq(&:downcase)
      .first(MAX_INTERESTS)
  end
end
