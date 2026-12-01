# == Schema Information
#
# Table name: sticker_deliveries
#
#  id              :bigint           not null, primary key
#  attempt_key     :string           not null
#  file_version    :string           not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :integer          not null
#  conversation_id :integer          not null
#  in_reply_to_id  :integer
#  message_id      :integer
#  sticker_id      :bigint           not null
#  user_id         :integer
#
# Indexes
#
#  index_sticker_deliveries_on_account_id                       (account_id)
#  index_sticker_deliveries_on_conversation_id                  (conversation_id)
#  index_sticker_deliveries_on_conversation_id_and_attempt_key  (conversation_id,attempt_key) UNIQUE
#  index_sticker_deliveries_on_message_id                       (message_id)
#  index_sticker_deliveries_on_sticker_id                       (sticker_id)
#  index_sticker_deliveries_on_user_id                          (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (conversation_id => conversations.id) ON DELETE => cascade
#  fk_rails_...  (message_id => messages.id) ON DELETE => nullify
#  fk_rails_...  (sticker_id => stickers.id) ON DELETE => cascade
#  fk_rails_...  (user_id => users.id) ON DELETE => nullify
#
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
