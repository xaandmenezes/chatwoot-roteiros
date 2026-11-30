class Psr::ConversationStageTransition < ApplicationRecord
  self.table_name = 'psr_conversation_stage_transitions'

  SOURCES = %w[label viari manual system].freeze

  belongs_to :account
  belongs_to :conversation
  belongs_to :stage, class_name: 'Psr::FunnelStage', inverse_of: :stage_transitions

  scope :active, -> { where(exited_at: nil) }
  scope :chronological, -> { order(entered_at: :asc, id: :asc) }

  before_validation :sync_conversation_relations

  validates :account_id, presence: true
  validates :source, presence: true, inclusion: { in: SOURCES }
  validates :entered_at, presence: true
  validate :conversation_belongs_to_account
  validate :stage_belongs_to_account

  private

  def sync_conversation_relations
    self.account_id ||= conversation&.account_id
    self.entered_at ||= Time.current
    self.metadata = {} unless metadata.is_a?(Hash)
  end

  def conversation_belongs_to_account
    return unless conversation.present? && account_id.present?
    return if conversation.account_id == account_id

    errors.add(:conversation_id, 'must belong to the same account')
  end

  def stage_belongs_to_account
    return unless stage.present? && account_id.present?
    return if stage.account_id == account_id

    errors.add(:stage_id, 'must belong to the same account')
  end
end
