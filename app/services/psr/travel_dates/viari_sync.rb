class Psr::TravelDates::ViariSync
  ARRIVAL_KEYS = %w[dataChegada periodoInicio data_de_chegada].freeze
  DEPARTURE_KEYS = %w[dataPartida periodoFim fim_da_viagem].freeze
  NESTED_KEYS = %w[cliente orcamento data].freeze

  def self.prefill_dates(contact)
    return {} unless contact

    attrs = contact.custom_attributes
    attrs = {} unless attrs.is_a?(Hash)

    {
      'dataChegada' => Psr::TravelDates::DateNormalizer.format_viari(attrs[Psr::TravelDates::DateNormalizer::START_KEY]),
      'dataPartida' => Psr::TravelDates::DateNormalizer.format_viari(attrs[Psr::TravelDates::DateNormalizer::END_KEY])
    }.compact
  end

  def self.sync_from_payload(contact:, payload:)
    return unless contact && payload.is_a?(Hash)

    dates = extract_dates(payload)
    return if dates.empty?

    Psr::TravelDates::ContactUpdater.new(contact).update(
      dates: dates,
      source: 'viari',
      force: false
    )
  end

  def self.extract_dates(payload)
    candidates = candidate_hashes(payload)
    arrival = first_valid_date(candidates, ARRIVAL_KEYS)
    departure = first_valid_date(candidates, DEPARTURE_KEYS)

    {
      Psr::TravelDates::DateNormalizer::START_KEY => arrival,
      Psr::TravelDates::DateNormalizer::END_KEY => departure
    }.compact
  end

  def self.candidate_hashes(payload)
    stringified = payload.stringify_keys
    nested = extract_nested_hashes(stringified)
    data_hash = stringified['data']
    nested += extract_nested_hashes(data_hash.stringify_keys) if data_hash.is_a?(Hash)
    nested + [stringified]
  end

  def self.extract_nested_hashes(hash)
    NESTED_KEYS.filter_map do |key|
      entry = hash[key]
      entry.stringify_keys if entry.is_a?(Hash)
    end
  end

  def self.first_valid_date(candidates, keys)
    candidates.each do |hash|
      keys.each do |key|
        parsed = Psr::TravelDates::DateNormalizer.format_viari(hash[key])
        return parsed if parsed.present?
      end
    end
    nil
  end

  private_class_method :extract_dates, :candidate_hashes, :extract_nested_hashes, :first_valid_date
end
