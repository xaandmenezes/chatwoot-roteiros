class Catalog < ApplicationRecord
  PDF_CONTENT_TYPE = 'application/pdf'.freeze
  MAX_FILE_SIZE = 30.megabytes
  DEFAULT_FILENAME = 'catalogo'.freeze

  has_one_attached :file
  has_many :deliveries, class_name: 'CatalogDelivery', dependent: :restrict_with_exception, inverse_of: :catalog

  validates :title, presence: true, length: { maximum: 255 }
  validates :category, length: { maximum: 255 }
  validates :validity_description, length: { maximum: 5000 }
  validates :file, presence: true, on: :create
  validate :acceptable_file, if: -> { file.attached? }

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :ordered, -> { order(updated_at: :desc) }

  def self.search(query)
    term = query.to_s.delete("\0").strip
    return all if term.blank?

    pattern = "%#{sanitize_sql_like(term)}%"
    where(arel_table[:title].matches(pattern).or(arel_table[:category].matches(pattern)))
  end

  def archived?
    archived_at.present?
  end

  def file_version
    file.blob.id.to_s if file.attached?
  end

  def pdf_filename
    base = title.to_s.gsub(/[[:cntrl:]]/, ' ').gsub(%r{[\\/]}, '-').squish
    base = DEFAULT_FILENAME if base.blank?
    "#{base}.pdf"
  end

  private

  def acceptable_file
    errors.add(:file, :invalid_file_type) unless file.blob.content_type == PDF_CONTENT_TYPE
    errors.add(:file, :too_large) if file.blob.byte_size > MAX_FILE_SIZE
  end
end
