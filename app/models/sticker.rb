# == Schema Information
#
# Table name: stickers
#
#  id                :bigint           not null, primary key
#  animated          :boolean          default(FALSE), not null
#  archived_at       :datetime
#  category          :string
#  height            :integer
#  pack_name         :string
#  pack_publisher    :string
#  title             :string           not null
#  width             :integer
#  created_at        :datetime         not null
#  updated_at        :datetime         not null
#  account_id        :integer          not null
#  created_by_id     :integer
#  source_message_id :integer
#
# Indexes
#
#  index_stickers_on_account_id_and_archived_at  (account_id,archived_at)
#  index_stickers_on_account_id_and_updated_at   (account_id,updated_at)
#  index_stickers_on_created_by_id               (created_by_id)
#  index_stickers_on_source_message_id           (source_message_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (created_by_id => users.id) ON DELETE => nullify
#  fk_rails_...  (source_message_id => messages.id) ON DELETE => nullify
#
class Sticker < ApplicationRecord
  ALLOWED_CONTENT_TYPES = %w[image/png image/jpeg image/gif image/webp].freeze
  MAX_FILE_SIZE = 16.megabytes
  MAX_ANIMATED_WEBP_SIZE = 1.megabyte
  ANIMATED_WEBP_DIMENSION = 512
  DEFAULT_PACK_NAME = 'Porto Seguro Roteiros'.freeze
  DEFAULT_PACK_PUBLISHER = 'Porto Seguro Roteiros'.freeze
  DEFAULT_FILENAME = 'sticker'.freeze
  CONTENT_TYPE_EXTENSIONS = {
    'image/webp' => 'webp',
    'image/png' => 'png',
    'image/jpeg' => 'jpg',
    'image/gif' => 'gif'
  }.freeze

  belongs_to :account
  belongs_to :created_by, class_name: 'User', optional: true
  belongs_to :source_message, class_name: 'Message', optional: true

  has_one_attached :file
  has_many :deliveries, class_name: 'StickerDelivery', dependent: :destroy, inverse_of: :sticker

  validates :title, presence: true, length: { maximum: 255 }
  validates :category, length: { maximum: 255 }
  validates :pack_name, length: { maximum: 128 }
  validates :pack_publisher, length: { maximum: 128 }
  validates :file, presence: true
  validate :acceptable_file, if: :inspectable_file_attached?

  scope :active, -> { where(archived_at: nil) }
  scope :archived, -> { where.not(archived_at: nil) }
  scope :ordered, -> { order(updated_at: :desc, id: :desc) }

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

  def effective_pack_name
    pack_name.presence || account&.sticker_pack_name.presence || ENV.fetch('RYZE_STICKER_PACK_NAME', DEFAULT_PACK_NAME).presence || DEFAULT_PACK_NAME
  end

  def effective_pack_publisher
    pack_publisher.presence ||
      account&.sticker_pack_publisher.presence ||
      ENV.fetch('RYZE_STICKER_PACK_PUBLISHER', DEFAULT_PACK_PUBLISHER).presence ||
      DEFAULT_PACK_PUBLISHER
  end

  def download_filename
    base = title.to_s.gsub(/[[:cntrl:]]/, ' ').gsub(%r{[\\/]}, '-').squish
    base = DEFAULT_FILENAME if base.blank?
    extension = CONTENT_TYPE_EXTENSIONS.fetch(file.attached? ? file.content_type : nil, 'webp')
    "#{base}.#{extension}"
  end

  private

  def file_attachment_change
    change = attachment_changes['file']
    change if change.is_a?(ActiveStorage::Attached::Changes::CreateOne)
  end

  def inspectable_file_attached?
    file.attached? && file_attachment_change.present?
  end

  def acceptable_file
    blob = file.blob
    unless ALLOWED_CONTENT_TYPES.include?(blob.content_type)
      errors.add(:file, :invalid_file_type)
      return
    end

    inspection = Stickers::FileInspector.new(file_attachment_change, content_type: blob.content_type).perform
    unless inspection.valid && inspection.content_type == blob.content_type
      errors.add(:file, :invalid_file_type)
      return
    end

    validate_file_limits(blob, inspection)
    apply_inspection_metadata(inspection) if errors[:file].empty?
  end

  def validate_file_limits(blob, inspection)
    if inspection.content_type == 'image/webp' && inspection.animated
      errors.add(:file, :animated_webp_too_large) if blob.byte_size > MAX_ANIMATED_WEBP_SIZE
      if inspection.width != ANIMATED_WEBP_DIMENSION || inspection.height != ANIMATED_WEBP_DIMENSION
        errors.add(:file, :animated_webp_invalid_dimensions)
      end
    elsif blob.byte_size > MAX_FILE_SIZE
      errors.add(:file, :too_large)
    end
  end

  def apply_inspection_metadata(inspection)
    self.animated = inspection.animated
    self.width = inspection.width
    self.height = inspection.height
  end
end
