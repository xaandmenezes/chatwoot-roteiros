class Psr::TravelDates::PayloadNormalizer
  MAX_INTERESTS = 10
  MAX_INTEREST_LENGTH = 80
  MAX_EVIDENCE_LENGTH = 400
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY

  def self.normalize(raw_payload, confidence_key: 'confidence', evidence_key: 'evidence')
    payload = raw_payload.is_a?(Hash) ? raw_payload.stringify_keys : {}
    normalized = Psr::TravelDates::DateNormalizer.normalize_pair(
      data_de_chegada: payload[START_KEY],
      fim_da_viagem: payload[END_KEY]
    )
    start_iso = normalized[:data_de_chegada]&.iso8601
    end_iso = normalized[:fim_da_viagem]&.iso8601
    has_dates = start_iso.present? || end_iso.present?

    {
      data_de_chegada: start_iso,
      fim_da_viagem: end_iso,
      confidence: normalize_confidence(payload[confidence_key], coherent: normalized[:coherent], has_dates: has_dates),
      evidence: normalize_evidence(payload[evidence_key]),
      interests: normalize_interests(payload['interests'])
    }
  end

  def self.normalize_confidence(raw, coherent:, has_dates:)
    return 'low' unless coherent && has_dates

    candidate = raw.to_s.strip.downcase
    Psr::TravelDates::ExtractionSchema::CONFIDENCE_LEVELS.include?(candidate) ? candidate : 'low'
  end

  def self.normalize_evidence(raw)
    raw.to_s.strip.truncate(MAX_EVIDENCE_LENGTH).presence
  end

  def self.normalize_interests(raw)
    Array(raw)
      .filter_map { |item| item.to_s.strip.truncate(MAX_INTEREST_LENGTH).presence }
      .uniq(&:downcase)
      .first(MAX_INTERESTS)
  end

  private_class_method :normalize_confidence, :normalize_evidence, :normalize_interests
end
