class Catalogs::Deliver
  class Error < StandardError
    def code
      'catalog_delivery_failed'
    end
  end

  class CatalogArchived < Error
    def code
      'catalog_archived'
    end
  end

  class CatalogChanged < Error
    def code
      'catalog_changed'
    end
  end

  class AttemptMismatch < Error
    def code
      'catalog_attempt_mismatch'
    end
  end

  def initialize(catalog:, conversation:, user:, attempt_key:, file_version:)
    @catalog = catalog
    @conversation = conversation
    @user = user
    @attempt_key = attempt_key
    @file_version = file_version
  end

  def perform
    existing = existing_delivery
    return verify_attempt!(existing) if existing

    validate_delivery_attributes!
    ensure_sendable!
    upload, payload = prepare_delivery_payload
    CatalogDelivery.transaction do
      lock_and_revalidate_catalog!
      create_delivery(payload)
    end
  rescue ActiveRecord::RecordNotUnique
    verify_attempt!(existing_delivery!)
  rescue ActiveRecord::RecordInvalid => e
    verify_duplicate_delivery!(e)
  ensure
    upload&.tempfile&.close!
  end

  private

  def existing_delivery
    CatalogDelivery.find_by(conversation_id: @conversation.id, attempt_key: @attempt_key)
  end

  def existing_delivery!
    existing_delivery || raise(AttemptMismatch)
  end

  def verify_attempt!(delivery)
    raise AttemptMismatch unless delivery.catalog_id == @catalog.id && delivery.file_version == @file_version

    delivery
  end

  def validate_delivery_attributes!
    build_delivery.validate!
  end

  def build_delivery
    CatalogDelivery.new(
      catalog: @catalog,
      conversation: @conversation,
      user: @user,
      attempt_key: @attempt_key,
      file_version: @file_version
    )
  end

  def lock_and_revalidate_catalog!
    @catalog = Catalog.with_attached_file.lock.find(@catalog.id)
    ensure_sendable!
  end

  def ensure_sendable!
    raise CatalogArchived if @catalog.archived?
    raise CatalogChanged unless @catalog.file.attached?
    raise CatalogChanged unless @catalog.file_version == @file_version
  end

  def prepare_delivery_payload
    reused_blob = reusable_delivered_blob
    return [nil, Attachments::PdfBlobDeduplicator::ReusedBlob.new(blob: reused_blob)] if reused_blob

    upload = catalog_upload
    [upload, upload]
  end

  def verify_duplicate_delivery!(error)
    raise unless error.record.is_a?(CatalogDelivery)

    duplicate = existing_delivery
    raise unless duplicate

    verify_attempt!(duplicate)
  end

  def reusable_delivered_blob
    blob = @catalog.file.blob
    Attachments::PdfBlobDeduplicator.find_reusable(
      account_id: @conversation.account_id,
      checksum: blob.checksum,
      byte_size: blob.byte_size,
      filename: @catalog.pdf_filename,
      service_name: blob.service_name
    )
  end

  def create_delivery(upload)
    delivery = build_delivery
    delivery.save!
    message = Messages::MessageBuilder.new(@user, @conversation, message_params(upload)).perform
    delivery.update!(message: message)
    delivery
  end

  def message_params(upload)
    ActionController::Parameters.new(
      message_type: 'outgoing',
      content: nil,
      private: false,
      attachments: [upload]
    )
  end

  # The delivered attachment is an independent copy: replacing or archiving the
  # catalog later must not change the document already sent in a conversation.
  def catalog_upload
    tempfile = Tempfile.new(['catalog', '.pdf'])
    tempfile.binmode
    @catalog.file.blob.open { |source| IO.copy_stream(source, tempfile) }
    tempfile.rewind
    ActionDispatch::Http::UploadedFile.new(
      tempfile: tempfile,
      filename: @catalog.pdf_filename,
      type: Catalog::PDF_CONTENT_TYPE,
      head: ''
    )
  rescue ActiveStorage::FileNotFoundError
    tempfile&.close!
    @catalog = Catalog.with_attached_file.find(@catalog.id)
    ensure_sendable!
    raise CatalogChanged
  rescue StandardError
    tempfile&.close!
    raise
  end
end
