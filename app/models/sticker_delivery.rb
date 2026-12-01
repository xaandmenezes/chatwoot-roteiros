class StickerDelivery < ApplicationRecord
  MAX_ATTEMPT_KEY_LENGTH = 100

  belongs_to :account
  belongs_to :sticker
  belongs_to :conversation
  belongs_to :message, optional: true
  belongs_to :user, optional: true
  belongs_to :in_reply_to, class_name: 'Message', optional: true

  validates :attempt_key, presence: true, length: { maximum: MAX_ATTEMPT_KEY_LENGTH }
  validates :attempt_key, uniqueness: { scope: :conversation_id }
  validates :file_version, presence: true, length: { maximum: 255 }
end
