class Stickers::SaveFromMessage
  class Error < StandardError
    def code
      'sticker_source_invalid'
    end
  end

  class InvalidSource < Error
    def code
      'sticker_source_invalid'
    end
  end

  def initialize(account:, conversation:, message:, user:, params:)
    @account = account
    @conversation = conversation
    @message = message
    @user = user
    attributes = params.to_h.symbolize_keys
    @title = attributes[:title]
    @category = attributes[:category]
    @pack_name = attributes[:pack_name]
    @pack_publisher = attributes[:pack_publisher]
  end

  def perform
    attachment = validated_source_attachment
    upload = copy_attachment_upload(attachment.file.blob)
    @account.stickers.create!(
      title: @title,
      category: @category.presence,
      pack_name: @pack_name.presence,
      pack_publisher: @pack_publisher.presence,
      created_by: @user,
      source_message: @message,
      file: upload
    )
  ensure
    upload&.tempfile&.close!
  end

  private

  def valid_source_message?
    @message.present? && @message.conversation_id == @conversation.id &&
      @message.account_id == @account.id && !@message.deleted
  end

  def validated_source_attachment
    raise InvalidSource unless valid_source_message?

    attachments = @message.attachments.to_a
    attachment = attachments.first
    raise InvalidSource unless attachments.one? && attachment.image? && attachment.file.attached?

    attachment
  end

  def copy_attachment_upload(blob)
    extension = File.extname(blob.filename.to_s).presence || ".#{Sticker::CONTENT_TYPE_EXTENSIONS.fetch(blob.content_type, 'webp')}"
    tempfile = Tempfile.new(['sticker-source', extension])
    tempfile.binmode
    blob.open { |source| IO.copy_stream(source, tempfile) }
    tempfile.rewind
    ActionDispatch::Http::UploadedFile.new(
      tempfile: tempfile,
      filename: blob.filename.to_s.presence || "sticker#{extension}",
      type: blob.content_type,
      head: ''
    )
  rescue ActiveStorage::FileNotFoundError
    tempfile&.close!
    raise InvalidSource
  rescue StandardError
    tempfile&.close!
    raise
  end
end
