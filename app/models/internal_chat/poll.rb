class InternalChat::Poll < ApplicationRecord
  belongs_to :message, class_name: 'InternalChat::Message', foreign_key: :internal_chat_message_id, inverse_of: :poll

  has_many :options, -> { order(position: :asc, id: :asc) },
           class_name: 'InternalChat::PollOption', foreign_key: :internal_chat_poll_id,
           dependent: :destroy, inverse_of: :poll
  has_many :votes, through: :options

  accepts_nested_attributes_for :options, allow_destroy: true

  validates :question, presence: true, length: { maximum: 500 }
  validate :minimum_two_options

  def expired?
    expires_at.present? && expires_at <= Time.current
  end

  def total_votes
    options.sum(:votes_count)
  end

  def user_voted_option_ids(user)
    return [] if user.blank?

    votes.where(user_id: user.id).pluck(:internal_chat_poll_option_id)
  end

  private

  def minimum_two_options
    remaining_options = options.reject(&:marked_for_destruction?)
    return if remaining_options.size >= 2

    errors.add(:options, I18n.t('errors.internal_chat.poll_minimum_options'))
  end
end
