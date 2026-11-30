FactoryBot.define do
  factory :catalog do
    title { "Catalogo #{SecureRandom.hex(4)}" }
    category { 'Viagens' }
    validity_description { 'Valido ate 31/12/2026.' }

    after(:build) do |catalog|
      catalog.file.attach(io: Rails.root.join('spec/assets/sample.pdf').open, filename: 'sample.pdf',
                          content_type: 'application/pdf')
    end
  end
end
