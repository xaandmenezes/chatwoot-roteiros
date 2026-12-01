class Stickers::Deliver
  class Error < StandardError
    def code
      'sticker_delivery_failed'
    end
  end

  class StickerArchived < Error
    def code
      'sticker_archived'
    end
  end

  class StickerChanged < Error
    def code
      'sticker_changed'
    end
  end

  class AttemptMismatch < Error
    def code
      'sticker_attempt_mismatch'
    end
  end

  class UnsupportedConversation < Error
    def code
      'sticker_channel_unsupported'
    end
  end

  class InvalidReplyTarget < Error
    def code
      'sticker_invalid_reply_target'
    end
  end

  def initialize(sticker:, conversation:, user:, params:)
    @sticker = sticker
    @conversation = conversation
    @user = user
    delivery = params.to_h.symbolize_keys
    @attempt_key = delivery[:attempt_key]
    @file_version = delivery[:file_version]
    @in_reply_to = delivery[:in_reply_to]
  end

  def perform
    ensure_supported_conversation!
    existing = existing_delivery
    return verify_attempt!(existing) if existing

    reply_target = resolve_reply_target
    validate_delivery_attributes!(reply_target)
    ensure_sendable!
    execute_delivery(reply_target)
  rescue ActiveRecord::RecordNotUnique
    verify_attempt!(existing_delivery!)
  rescue ActiveRecord::RecordInvalid => e
    handle_record_invalid(e)
  end

  private

  def execute_delivery(reply_target)
    upload = sticker_upload
    StickerDelivery.transaction do
      lock_and_revalidate_sticker!
      create_delivery(upload, reply_target)
    end
  ensure
    upload&.tempfile&.close!
  end

  def handle_record_invalid(exception)
    raise exception unless exception.record.is_a?(StickerDelivery)

    duplicate = existing_delivery
    raise exception unless duplicate

    verify_attempt!(duplicate)
  end

  def ensure_supported_conversation!
    raise UnsupportedConversation unless Ryze::OutboundDelivery.configured_pilot?(@conversation)
    raise Error, 'Sticker does not belong to conversation account' unless @sticker.account_id == @conversation.account_id
  end

  def existing_delivery
    StickerDelivery.find_by(conversation_id: @conversation.id, attempt_key: @attempt_key)
  end

  def existing_delivery!
    existing_delivery || raise(AttemptMismatch)
  end

  def parsed_in_reply_to_id
    return nil if @in_reply_to.blank?

    reply_id = Integer(@in_reply_to.to_s, 10, exception: false)
    reply_id&.positive? ? reply_id : :invalid
  end

  def verify_attempt!(delivery)
    matches = delivery.sticker_id == @sticker.id &&
              delivery.file_version == @file_version &&
              delivery.in_reply_to_id == parsed_in_reply_to_id
    raise AttemptMismatch unless matches

    delivery
  end

  def resolve_reply_target
    return nil if @in_reply_to.blank?

    reply_id = parsed_in_reply_to_id
    raise InvalidReplyTarget if reply_id == :invalid

    target = @conversation.messages.find_by(id: reply_id, private: false)
    raise InvalidReplyTarget if target.nil? || target.deleted

    target
  end

  def validate_delivery_attributes!(reply_target)
    build_delivery(reply_target).validate!
  end

  def build_delivery(reply_target)
    StickerDelivery.new(
      account_id: @conversation.account_id,
      sticker: @sticker,
      conversation: @conversation,
      user: @user,
      attempt_key: @attempt_key,
      file_version: @file_version,
      in_reply_to_id: reply_target&.id
    )
  end

  def lock_and_revalidate_sticker!
    @sticker = Sticker.with_attached_file.lock.find(@sticker.id)
    ensure_sendable!
  end

  def ensure_sendable!
    raise StickerArchived if @sticker.archived?
    raise StickerChanged unless @sticker.file.attached?
    raise StickerChanged unless @sticker.file_version == @file_version
  end

  def create_delivery(upload, reply_target)
    delivery = build_delivery(reply_target)
    delivery.save!
    message = build_sticker_message(upload, reply_target)
    Ryze::OutboundDelivery.prepare_sticker(
      message,
      pack_name: @sticker.effective_pack_name,
      pack_publisher: @sticker.effective_pack_publisher
    )
    message.save!
    delivery.update!(message: message)
    delivery
  end

  def build_sticker_message(upload, reply_target)
    message = @conversation.messages.build(
      account_id: @conversation.account_id,
      inbox_id: @conversation.inbox_id,
      message_type: :outgoing,
      content_type: :sticker,
      content: nil,
      private: false,
      sender: @user,
      content_attributes: reply_attributes(reply_target)
    )
    message.attachments.build(
      account_id: @conversation.account_id,
      file: upload,
      file_type: :image,
      meta: { 'is_sticker' => true, 'animated' => @sticker.animated }
    )
    message
  end

  def reply_attributes(reply_target)
    return nil unless reply_target

    { in_reply_to: reply_target.id, in_reply_to_external_id: reply_target.source_id.presence }.compact
  end

  # The delivered attachment is an independent copy: replacing or archiving the
  # sticker later must not change the sticker already sent in a conversation.
  def sticker_upload
    extension = ".#{Sticker::CONTENT_TYPE_EXTENSIONS.fetch(@sticker.file.content_type, 'webp')}"
    tempfile = Tempfile.new(['sticker', extension])
    tempfile.binmode
    @sticker.file.blob.open { |source| IO.copy_stream(source, tempfile) }
    tempfile.rewind
    ActionDispatch::Http::UploadedFile.new(
      tempfile: tempfile,
      filename: @sticker.download_filename,
      type: @sticker.file.content_type,
      head: ''
    )
  rescue ActiveStorage::FileNotFoundError
    tempfile&.close!
    @sticker = Sticker.with_attached_file.find(@sticker.id)
    ensure_sendable!
    raise StickerChanged
  rescue StandardError
    tempfile&.close!
    raise
  end
end
