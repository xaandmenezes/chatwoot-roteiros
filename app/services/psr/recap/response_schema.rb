class Psr::Recap::ResponseSchema < Schematist::Schema
  boolean :changed,
          description: 'True when the conversation introduces relevant new facts that change the Recap; false when no update is needed.'
  string :summary,
         description: 'Concise Brazilian Portuguese Recap (2 to 4 short sentences, max 420 characters, plain prose, no bullets or PII).'
  string :data_de_chegada,
         description: 'Exact arrival date in YYYY-MM-DD when explicitly stated or computable from conversation, or empty string.'
  string :fim_da_viagem,
         description: 'Exact departure/end date in YYYY-MM-DD when explicitly stated or computable from conversation, or empty string.'
  string :dates_confidence,
         description: 'One of: high (explicit/exact travel dates), medium (inferred/partial), or low (uncertain or no travel dates).'
  string :dates_evidence,
         description: 'Short Portuguese justification for extracted travel dates, or empty string when none.'
  array :interests,
        of: :string,
        description: 'Short Portuguese tags for tours, group profile, lodging, or travel needs (empty array if none).'
end
