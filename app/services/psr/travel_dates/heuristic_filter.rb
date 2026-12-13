class Psr::TravelDates::HeuristicFilter
  ACCENTED_CHARS = 'áàâãäéèêëíìîïóòôõöúùûüçÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇ'.freeze
  PLAIN_CHARS = 'aaaaaeeeeiiiiooooouuuucaaaaaeeeeiiiiooooouuuuc'.freeze

  DAY_FRAGMENT = '(?:0?[1-9]|[12]\d|3[01])'.freeze
  MONTH_NUM_FRAGMENT = '(?:0?[1-9]|1[0-2])'.freeze
  TWO_DIGIT_MONTH_FRAGMENT = '(?:0[1-9]|1[0-2])'.freeze
  MONTH_WORD_FRAGMENT = %w[
    janeiro fevereiro marco abril maio junho julho agosto setembro outubro novembro dezembro
    jan fev mar abr mai jun jul ago set out nov dez
  ].join('|').freeze
  WEEKDAY_FRAGMENT = %w[
    segunda(?:-feira)? terca(?:-feira)? quarta(?:-feira)? quinta(?:-feira)?
    sexta(?:-feira)? sabado domingo
  ].join('|').freeze
  NON_DATE_UNIT_FRAGMENT = %w[
    pessoas? adultos? criancas? minutos? horas? reais metros? km anos? passeios? parcelas?
    dias? noites? diarias? x
  ].join('|').freeze
  TRAVEL_ANCHOR_FRAGMENT = %w[
    cheg(?:o|a|amos|ada|ando|ar(?:ei|emos)?|uei)
    volt(?:o|a|amos|ando|ar(?:ei|emos)?|ei)
    embarqu(?:e|ei|amos)
    desembarqu(?:e|ei|amos)
    retorno partida check-?in check-?out
  ].join('|').freeze

  FALSE_POSITIVE_PATTERNS = [
    /\bbate[\s-]+e[\s-]+volta\b/,
    /\bja\s+volto\b/,
    /\bdar\s+uma\s+volta\b/,
    /\bde\s+volta\s+(?:pra|para)\s+casa\b/,
    /\bcheg(?:ar|o|uei|ando)\s+(?:em\s+casa|no\s+trabalho|no\s+escritorio)\b/,
    /\br\$\s*\d+(?:[.,]\d+)*/
  ].freeze

  RESCHEDULE_PATTERNS = [
    /\bremarc(?:ar|acao|ando|ado|amos|ou)\b|\bremarquei\b/,
    /\breagend(?:ar|amento|ando|ado|amos|ei|ou)\b/,
    /\badi(?:ar|amento|ando|ado|amos|ei|ou)\b/,
    /\bantecip(?:ar|acao|ando|ado|amos|ei|ou)\b/,
    /\b(?:alter|mud)(?:ar|ei|amos|ou)\s+(?:a\s+|as\s+)?(?:datas?|viagem|chegada|volta|retorno|embarque|voo)\b/,
    /\b(?:troc(?:ar|amos|ou)|troquei)\s+(?:a\s+|as\s+)?(?:datas?|viagem|chegada|volta|retorno|embarque|voo)\b/,
    /\bnovas?\s+datas?\b/
  ].freeze

  STRONG_PATTERNS = [
    %r{(?<![\d/])#{DAY_FRAGMENT}/#{MONTH_NUM_FRAGMENT}(?:/(?:20)?\d{2})?(?![\d/])},
    /(?<![\d-])20\d{2}-#{TWO_DIGIT_MONTH_FRAGMENT}-(?:0[1-9]|[12]\d|3[01])(?![\d-])/,
    /(?<![\d-])#{DAY_FRAGMENT}-#{TWO_DIGIT_MONTH_FRAGMENT}(?:-(?:20)?\d{2})?(?![\d-])/,
    /(?<![a-z\d.])#{DAY_FRAGMENT}\.#{TWO_DIGIT_MONTH_FRAGMENT}(?:\.(?:20)?\d{2})?(?![\d.%])(?!\s*(?:reais|km|metros?|horas?|minutos?)\b)/,
    %r{(?<![\d.,])#{DAY_FRAGMENT}(?:\s*/\s*|\s+de\s+|\s+)(?:#{MONTH_WORD_FRAGMENT})\.?(?![a-z])},
    /\bdias?\s+#{DAY_FRAGMENT}\b/,
    /(?<![a-z\d.,])(?:(?:do|de|entre)\s+)?#{DAY_FRAGMENT}\s*(?:a|ao|ate)\s*#{DAY_FRAGMENT}\b(?!\s*(?:#{NON_DATE_UNIT_FRAGMENT})\b)(?![.,]\d|[:h%])/,
    /\bentre\s+(?:os\s+dias\s+|dias?\s+)?#{DAY_FRAGMENT}\s+e\s+#{DAY_FRAGMENT}\b(?!\s*(?:#{NON_DATE_UNIT_FRAGMENT})\b)(?![.,]\d|[:h%])/,
    /\b(?:depois\s+de\s+)?amanha\b/,
    /\b(?:proxima|proximo|nessa|nesse|nesta|neste|esta|este)\s+(?:#{WEEKDAY_FRAGMENT}|semana|fim\s+de\s+semana|fds)\b/,
    /\b(?:#{WEEKDAY_FRAGMENT})\s+(?:que\s+vem|agora|proxima|proximo)\b/
  ].freeze

  ANCHOR_DAY_PATTERN =
    /\b(?:#{TRAVEL_ANCHOR_FRAGMENT})(?:[^\d\n.!?]{1,25})(?<![a-z\d.,])#{DAY_FRAGMENT}\b(?!\s*(?:#{NON_DATE_UNIT_FRAGMENT})\b)(?![.,]\d|[:h%])/

  def self.match?(text)
    normalized = normalize_text(text)
    return false if normalized.blank?

    sanitized = strip_false_positives(normalized)
    STRONG_PATTERNS.any? { |pattern| pattern.match?(sanitized) } || ANCHOR_DAY_PATTERN.match?(sanitized)
  end

  def self.reschedule_match?(text)
    normalized = normalize_text(text)
    return false if normalized.blank?

    RESCHEDULE_PATTERNS.any? { |pattern| pattern.match?(normalized) }
  end

  def self.normalize_text(text)
    text.to_s.strip.downcase.tr(ACCENTED_CHARS, PLAIN_CHARS)
  end

  def self.strip_false_positives(text)
    FALSE_POSITIVE_PATTERNS.reduce(text) { |cleaned, pattern| cleaned.gsub(pattern, ' ') }
  end

  private_class_method :normalize_text, :strip_false_positives
end
