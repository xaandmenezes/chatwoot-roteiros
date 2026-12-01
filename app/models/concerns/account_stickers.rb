module AccountStickers
  extend ActiveSupport::Concern

  included do
    store_accessor :settings, :sticker_pack_name, :sticker_pack_publisher

    has_many :stickers, dependent: :destroy_async
    has_many :sticker_deliveries, dependent: :destroy_async
  end
end
