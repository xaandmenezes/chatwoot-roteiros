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

    ensure_sendable!
    upload = catalog_upload
    CatalogDelivery.transaction { create_delivery(upload) }
  rescue ActiveRecord::RecordNotUnique
    verify_attempt!(existing_delivery!)
  rescue ActiveRecord::RecordInvalid => e
    raise unless e.record.is_a?(CatalogDelivery)

    duplicate = existing_delivery
    raise unless duplicate

    verify_attempt!(duplicate)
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

  def ensure_sendable!
    raise CatalogArchived if @catalog.archived?
    raise CatalogChanged unless @catalog.file.attached?
    raise CatalogChanged unless @catalog.file_version == @file_version
  end

  def create_delivery(upload)
    delivery = CatalogDelivery.create!(
      catalog: @catalog,
      conversation: @conversation,
      user: @user,
      attempt_key: @attempt_key,
      file_version: @file_version
    )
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
  rescue StandardError
    tempfile&.close!
    raise
  end
end
