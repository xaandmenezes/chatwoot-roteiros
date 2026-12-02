class InternalChat::Category < ApplicationRecord
  belongs_to :account
  has_many :channels, class_name: 'InternalChat::Channel', dependent: :nullify, inverse_of: :category

  validates :name, presence: true, length: { maximum: 100 }
  validates :name, uniqueness: { scope: :account_id }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }

  scope :ordered, -> { order(position: :asc, id: :asc) }
end
