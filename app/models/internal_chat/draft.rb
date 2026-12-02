class InternalChat::Draft < ApplicationRecord
  belongs_to :account
  belongs_to :user
  belongs_to :channel, class_name: 'InternalChat::Channel', foreign_key: :internal_chat_channel_id, inverse_of: :drafts
  belongs_to :parent, class_name: 'InternalChat::Message', optional: true

  validates :content, presence: true
end
