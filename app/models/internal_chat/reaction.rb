class InternalChat::Reaction < ApplicationRecord
  belongs_to :message, class_name: 'InternalChat::Message', foreign_key: :internal_chat_message_id, inverse_of: :reactions
  belongs_to :user

  validates :emoji, presence: true, length: { maximum: 32 }
  validates :emoji, uniqueness: { scope: [:internal_chat_message_id, :user_id] }
end
