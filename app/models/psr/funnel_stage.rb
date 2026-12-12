class Psr::FunnelStage < ApplicationRecord
  self.table_name = 'psr_funnel_stages'

  ROLES = %w[lead open_quote converted lost other].freeze

  belongs_to :account
  has_many :conversations,
           foreign_key: :psr_funnel_stage_id,
           inverse_of: :psr_funnel_stage,
           dependent: :nullify
  has_many :stage_transitions,
           class_name: 'Psr::ConversationStageTransition',
           foreign_key: :stage_id,
           inverse_of: :stage,
           dependent: :destroy

  scope :active, -> { where(active: true) }
  scope :ordered, -> { order(position: :asc, id: :asc) }

  before_validation :normalize_attributes

  validates :account_id, presence: true
  validates :name, presence: true
  validates :slug, presence: true, uniqueness: { scope: :account_id }
  validates :role, presence: true, inclusion: { in: ROLES }
  validates :position, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :color, presence: true
  validates :active, inclusion: { in: [true, false] }

  private

  def normalize_attributes
    self.name = name.to_s.strip.presence
    self.slug = normalized_slug
    self.role = role.to_s.strip.presence || 'other'
    self.color = color.to_s.strip.presence || '#6366f1'
    self.label_titles = normalized_label_titles
  end

  def normalized_slug
    raw_slug = slug.presence || name
    raw_slug.present? ? raw_slug.to_s.strip.parameterize : nil
  end

  def normalized_label_titles
    raw_labels = label_titles.is_a?(Hash) ? [] : Array(label_titles)
    raw_labels.map { |title| title.to_s.strip.downcase }.compact_blank.uniq
  end
end
