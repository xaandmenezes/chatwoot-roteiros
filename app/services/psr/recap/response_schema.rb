class Psr::Recap::ResponseSchema < Schematist::Schema
  boolean :changed,
          description: 'True when the conversation introduces relevant new facts that change the Recap; false when no update is needed.'
  string :summary,
         description: 'Concise Brazilian Portuguese Recap (2 to 4 short sentences, max 420 characters, plain prose, no bullets or PII).'
end
