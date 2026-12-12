class Psr::TravelDates::HeuristicFilter
  MONTHS_PATTERN = /\b(?:janeiro|fevereiro|mar[cç]o|abril|maio|junho|julho|agosto|setembro|outubro|novembro|dezembro)\b/i

  RESCHEDULE_PATTERNS = [
    /\bremarc(?:ar|a[cç][aã]o|ando|ado|amos|ou)\b|\bremarquei\b/i,
    /\breagend(?:ar|amento|ando|ado|amos|ei|ou)\b/i,
    /\badi(?:ar|amento|ando|ado|amos|ei|ou)\b/i,
    /\bantecip(?:ar|a[cç][aã]o|ando|ado|amos|ei|ou)\b/i,
    /\b(?:alter|mud)(?:ar|ei|amos|ou)\s+(?:a\s+|as\s+)?(?:datas?|viagem|chegada|volta|retorno|embarque|voo)\b/i,
    /\b(?:troc(?:ar|amos|ou)|troquei)\s+(?:a\s+|as\s+)?(?:datas?|viagem|chegada|volta|retorno|embarque|voo)\b/i,
    /\bnovas?\s+datas?\b/i
  ].freeze

  PATTERNS = [
    %r{\b\d{1,2}/\d{1,2}(?:/\d{2,4})?\b},
    /\b20\d{2}-\d{2}-\d{2}\b/,
    MONTHS_PATTERN,
    /\bdias?\s+\d{1,2}\b/i,
    /\bcheg(?:o|amos|ada|ando|ar(?:ei|emos)?)\b/i,
    /\bvolt(?:o|amos|a|ando|ar(?:ei|emos)?)\b/i,
    /\b(?:embarque|desembarque|retorno|partida|check-?in|check-?out)\b/i,
    /\b\d+\s*(?:dias|noites|di[aá]rias)\b/i,
    /\b(?:r[eé]veillon|carnaval|feriado|feriad[aã]o|semana\s+santa|p[aá]scoa|natal|ano\s+novo)\b/i,
    *RESCHEDULE_PATTERNS
  ].freeze

  def self.match?(text)
    normalized = text.to_s.strip
    return false if normalized.blank?

    PATTERNS.any? { |pattern| pattern.match?(normalized) }
  end

  def self.reschedule_match?(text)
    normalized = text.to_s.strip
    return false if normalized.blank?

    RESCHEDULE_PATTERNS.any? { |pattern| pattern.match?(normalized) }
  end
end
