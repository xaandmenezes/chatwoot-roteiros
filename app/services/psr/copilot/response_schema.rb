class Psr::Copilot::ResponseSchema < Schematist::Schema
  string :answer,
         description: 'Helpful Markdown response for the support agent grounded in conversation messages, audio transcripts, contact data, and Viari.'
  string :suggested_reply,
         description: 'Customer-ready reply draft (conversational text without preamble) when suggesting a reply; otherwise empty string.'
  string :private_note_draft,
         description: 'Clean internal summary or shift handoff note ready to save as a private note when appropriate; otherwise empty string.'
  string :suggested_arrival_date,
         description: 'Exact arrival date (data_de_chegada) in YYYY-MM-DD only when unambiguously stated or calculable; otherwise empty string.'
  string :suggested_departure_date,
         description: 'Exact departure date (fim_da_viagem) in YYYY-MM-DD only when unambiguously stated or calculable; otherwise empty string.'
  string :travel_dates_evidence,
         description: 'Short Portuguese evidence supporting suggested travel dates; otherwise empty string.'
  array :interests,
        description: 'Short Portuguese tags for mentioned tours, destinations, group profile, or lodging.',
        max_items: 10,
        of: :string
end
