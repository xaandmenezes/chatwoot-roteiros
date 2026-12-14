# Allow audio attachments (call recordings, voice notes) to serve inline so the
# in-app <audio> player can stream them. Without this, ActiveStorage's blob model
# forces Content-Disposition: attachment for any MIME outside the default allowlist
# (images + PDF), which makes the browser download instead of play.
Rails.application.config.active_storage.content_types_allowed_inline += %w[
  audio/webm
  audio/ogg
  audio/mpeg
  audio/mp4
  audio/x-m4a
  audio/wav
  audio/x-wav
]

# Rails blocks the libvips loaders for these formats. Keep the originals downloadable
# without generating representation URLs that fail when the thumbnail is processed.
Rails.application.config.active_storage.variable_content_types -= %w[
  image/bmp
  image/vnd.microsoft.icon
  image/vnd.adobe.photoshop
]

module ActiveStorageDirectUploadMetadataFilter
  INTERNAL_METADATA_KEYS = %w[identified analyzed composed].freeze

  private

  def blob_args
    super.tap do |args|
      args[:metadata]&.except!(*INTERNAL_METADATA_KEYS, *INTERNAL_METADATA_KEYS.map(&:to_sym))
    end
  end
end

module ActiveStorageProxyRangeLimit
  STREAMING_MAX_RANGES = 1
  STREAMING_CHUNK_MAX_SIZE = 100.megabytes

  private

  def send_blob_byte_range_data(blob, range_header, disposition: nil)
    ranges = Rack::Utils.get_byte_ranges(range_header, blob.byte_size)
    return head(:range_not_satisfiable) unless valid_ranges?(ranges)

    super
  end

  def valid_ranges?(ranges)
    ranges.present? &&
      ranges.any?(&:present?) &&
      ranges.length <= STREAMING_MAX_RANGES &&
      ranges.sum { |range| range.end - range.begin } < STREAMING_CHUNK_MAX_SIZE
  end
end

# Block the default Rails direct-upload route. Dashboard and widget uploads both go
# through the scoped, authenticated /api/v1/... endpoints, so the bare route has no
# legitimate caller; leaving it open allows anonymous blob creation. Scoped subclasses
# call super and are exempt via the instance_of? check.
module ActiveStorageBareDirectUploadGuard
  extend ActiveSupport::Concern

  included do
    before_action :reject_bare_direct_upload
  end

  private

  def reject_bare_direct_upload
    head :forbidden if instance_of?(ActiveStorage::DirectUploadsController)
  end
end

# ActiveStorage::DiskController delegates to Rack::Files without setting Cache-Control.
# Because Rack::Files sets Last-Modified and Rails falls back to max-age=0, browsers
# revalidate the signed /disk/ URL within the 5-minute redirect cache window and hit
# Rack::Files' bare [304, {}, []] response (missing Last-Modified/Content-Type and
# emitted with Cache-Control: no-cache and Content-Length: 0), which causes Safari to
# render broken images until the redirect expires. Strip conditional request headers
# and cache successful responses privately for the signed URL lifetime.
module ActiveStorageDiskCacheControl
  def show
    request.delete_header('HTTP_IF_MODIFIED_SINCE')
    request.delete_header('HTTP_IF_NONE_MATCH')
    super
    expires_in(ActiveStorage.service_urls_expire_in, public: false, immutable: true) if response.successful?
  end
end

Rails.application.config.to_prepare do
  unless ActiveStorage::DirectUploadsController < ActiveStorageDirectUploadMetadataFilter
    ActiveStorage::DirectUploadsController.prepend(ActiveStorageDirectUploadMetadataFilter)
  end

  unless ActiveStorage::DirectUploadsController.include?(ActiveStorageBareDirectUploadGuard)
    ActiveStorage::DirectUploadsController.include(ActiveStorageBareDirectUploadGuard)
  end

  unless ActiveStorage::DiskController < ActiveStorageDiskCacheControl
    ActiveStorage::DiskController.prepend(ActiveStorageDiskCacheControl)
  end

  [ActiveStorage::Blobs::ProxyController, ActiveStorage::Blobs::RedirectController].each do |controller|
    controller.include(RestrictedAttachmentRedirect) unless controller < RestrictedAttachmentRedirect
  end

  representations = ActiveStorage::Representations::BaseController
  unless representations < RestrictedAttachmentRedirect
    # Route restricted files after set_blob and before creating a representation.
    representations.skip_before_action :set_representation
    representations.include(RestrictedAttachmentRedirect)
    representations.before_action :set_representation
  end

  ActiveStorage::Streaming.prepend(ActiveStorageProxyRangeLimit) unless ActiveStorage::Streaming < ActiveStorageProxyRangeLimit
end
