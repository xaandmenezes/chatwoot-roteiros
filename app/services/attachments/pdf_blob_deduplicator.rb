class Attachments::PdfBlobDeduplicator
  PDF_CONTENT_TYPE = 'application/pdf'.freeze
  CHUNK_SIZE = 5.megabytes
  CANDIDATE_LIMIT = 5

  ReusedBlob = Data.define(:blob) do
    delegate :content_type, to: :blob
  end

  NON_UPLOAD_CLASSES = [NilClass, String, ActiveStorage::Blob].freeze

  def self.deduplicable_upload?(upload)
    return false if NON_UPLOAD_CLASSES.any? { |klass| upload.is_a?(klass) } || upload.is_a?(ReusedBlob)
    return false unless upload_io_capable?(upload)

    normalized_content_type(upload.content_type) == PDF_CONTENT_TYPE
  end

  def self.find_for_upload(account_id:, upload:, service_name: default_service_name)
    return unless deduplicable_upload?(upload)

    checksum, byte_size = digest_upload(upload)
    return unless checksum && byte_size.positive?

    find_reusable(
      account_id: account_id,
      checksum: checksum,
      byte_size: byte_size,
      filename: upload.original_filename.to_s,
      service_name: service_name
    )
  end

  def self.find_reusable(account_id:, checksum:, byte_size:, filename:, service_name: default_service_name)
    return if [account_id, checksum, filename, service_name].any?(&:blank?) || byte_size.to_i <= 0

    outgoing_blob_ids = Attachment
                        .joins(:message, :file_attachment)
                        .where(account_id: account_id, messages: { message_type: :outgoing, private: false })
                        .select(ActiveStorage::Attachment.arel_table[:blob_id])

    ActiveStorage::Blob
      .where(
        service_name: service_name.to_s,
        content_type: PDF_CONTENT_TYPE,
        checksum: checksum,
        byte_size: byte_size,
        filename: filename.to_s
      )
      .where(id: outgoing_blob_ids)
      .order(:id)
      .limit(CANDIDATE_LIMIT)
      .find { |blob| !blob.composed && blob.service.exist?(blob.key) }
  end

  def self.default_service_name
    ActiveStorage::Blob.service.name.to_s
  end

  def self.upload_io_capable?(upload)
    upload.respond_to?(:original_filename) &&
      upload.respond_to?(:content_type) &&
      (upload.respond_to?(:tempfile) || upload.respond_to?(:to_io))
  end

  def self.normalized_content_type(content_type)
    content_type.to_s.split(';').first&.strip&.downcase
  end

  def self.digest_upload(upload)
    io = upload.respond_to?(:tempfile) ? upload.tempfile : upload.to_io
    return unless io.respond_to?(:rewind) && io.respond_to?(:read)

    compute_checksum_and_size(io)
  end

  def self.compute_checksum_and_size(io)
    io.rewind
    digest = ActiveStorage.checksum_implementation.new
    byte_size = 0
    buffer = ''.b
    while io.read(CHUNK_SIZE, buffer)
      byte_size += buffer.bytesize
      digest << buffer
    end
    [digest.base64digest, byte_size]
  ensure
    io.rewind
  end

  private_class_method :upload_io_capable?, :normalized_content_type, :digest_upload, :compute_checksum_and_size
end
