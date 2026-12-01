FactoryBot.define do
  factory :sticker do
    account
    title { "Figurinha #{SecureRandom.hex(4)}" }
    category { 'Saudações' }

    after(:build) do |sticker|
      next if sticker.file.attached?

      bits = (511 & 0x3FFF) | ((511 & 0x3FFF) << 14)
      webp = 'RIFF'.b + [17].pack('V') + 'WEBPVP8L'.b + [5].pack('V') + "\x2F".b + [bits].pack('V')
      sticker.file.attach(io: StringIO.new(webp), filename: 'sticker.webp', content_type: 'image/webp')
    end

    trait :png do
      after(:build) do |sticker|
        sticker.file.attach(io: Rails.root.join('spec/assets/avatar.png').open, filename: 'avatar.png', content_type: 'image/png')
      end
    end

    trait :animated_webp do
      after(:build) do |sticker|
        webp = 'RIFF'.b + [22].pack('V') + 'WEBPVP8X'.b + [10].pack('V') +
               [0x02, 0, 0, 0].pack('C4') + [255, 1, 0, 255, 1, 0].pack('C6')
        sticker.file.attach(io: StringIO.new(webp), filename: 'animated.webp', content_type: 'image/webp')
      end
    end

    trait :archived do
      archived_at { Time.current }
    end
  end
end
