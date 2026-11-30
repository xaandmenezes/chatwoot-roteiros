class Psr::LabelMapping < ApplicationRecord
  self.table_name = 'psr_label_mappings'

  MAPPING_TYPES = %w[origin passeio travel_month].freeze
  TRIMMED_STRING_ATTRS = %i[mapping_type canonical_value origin_channel utm_source utm_medium].freeze

  belongs_to :account

  scope :active, -> { where(active: true) }
  scope :by_type, ->(mapping_type) { where(mapping_type: mapping_type) }

  before_validation :normalize_attributes

  validates :account_id, presence: true
  validates :label_title, presence: true, uniqueness: { scope: [:account_id, :mapping_type] }
  validates :mapping_type, presence: true, inclusion: { in: MAPPING_TYPES }
  validates :canonical_value, presence: true
  validates :priority, presence: true, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :active, inclusion: { in: [true, false] }

  private

  def normalize_attributes
    self.label_title = label_title.to_s.strip.downcase.presence
    TRIMMED_STRING_ATTRS.each do |attr|
      self[attr] = self[attr].to_s.strip.presence
    end
    clear_origin_fields unless mapping_type == 'origin'
  end

  def clear_origin_fields
    self.origin_channel = nil
    self.utm_source = nil
    self.utm_medium = nil
  end
end
