class Psr::TravelDates::ExtractionSchema < Schematist::Schema
  CONFIDENCE_LEVELS = %w[high medium low].freeze

  string :data_de_chegada,
         description: 'Arrival date in YYYY-MM-DD format, or empty string if no exact day is stated (never guess from month-only text).'
  string :fim_da_viagem,
         description: 'Departure/end of trip date in YYYY-MM-DD format, or empty string if no exact calendar day is stated.'
  string :confidence,
         enum: CONFIDENCE_LEVELS,
         description: 'Confidence level: high for explicit unambiguous dates, medium for inferred or partial dates, low when uncertain or absent.'
  string :evidence,
         description: 'Brief Portuguese quote or rationale from the conversation supporting the extracted dates and customer interests.'
  array :interests,
        description: 'Short Portuguese tags for mentioned tours, destinations, group profile, lodging, or special needs.',
        max_items: 10,
        of: :string
end
