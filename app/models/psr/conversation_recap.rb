class Psr::ConversationRecap < ApplicationRecord
  self.table_name = 'psr_conversation_recaps'

  STATUSES = %w[idle updating failed].freeze
  STALE_UPDATING_AFTER = 2.minutes

  belongs_to :account, inverse_of: :psr_conversation_recaps
  belongs_to :conversation, inverse_of: :psr_conversation_recap

  before_validation :sync_account_from_conversation

  validates :account_id, presence: true
  validates :conversation_id, presence: true, uniqueness: true
  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :incremental_updates_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :daily_updates_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validate :conversation_belongs_to_account

  def idle?
    status == 'idle'
  end

  def updating?
    status == 'updating'
  end

  def failed?
    status == 'failed'
  end

  def actively_updating?(reference_time: Time.current)
    updating? && updated_at.present? && updated_at > reference_time - STALE_UPDATING_AFTER
  end

  def daily_updates_for(date = Date.current)
    daily_updates_date == date ? daily_updates_count : 0
  end

  private

  def sync_account_from_conversation
    self.account_id ||= conversation&.account_id
  end

  def conversation_belongs_to_account
    return if conversation.blank? || account_id.blank?
    return if conversation.account_id == account_id

    errors.add(:conversation_id, 'must belong to the same account')
  end
end
