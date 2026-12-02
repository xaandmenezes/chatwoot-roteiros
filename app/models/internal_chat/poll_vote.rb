class InternalChat::PollVote < ApplicationRecord
  belongs_to :option, class_name: 'InternalChat::PollOption', foreign_key: :internal_chat_poll_option_id,
                      counter_cache: :votes_count, inverse_of: :votes
  belongs_to :user

  validates :user_id, uniqueness: { scope: :internal_chat_poll_option_id }
end
