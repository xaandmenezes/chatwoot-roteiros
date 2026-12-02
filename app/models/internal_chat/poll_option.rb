class InternalChat::PollOption < ApplicationRecord
  belongs_to :poll, class_name: 'InternalChat::Poll', foreign_key: :internal_chat_poll_id, inverse_of: :options
  has_many :votes, class_name: 'InternalChat::PollVote', foreign_key: :internal_chat_poll_option_id,
                   dependent: :destroy, inverse_of: :option

  validates :text, presence: true, length: { maximum: 255 }
end
