class CatalogDelivery < ApplicationRecord
  MAX_ATTEMPT_KEY_LENGTH = 100

  belongs_to :catalog
  belongs_to :conversation
  belongs_to :message, optional: true
  belongs_to :user, optional: true

  validates :attempt_key, presence: true, length: { maximum: MAX_ATTEMPT_KEY_LENGTH }
  validates :attempt_key, uniqueness: { scope: :conversation_id }
  validates :file_version, presence: true, length: { maximum: 255 }
end
