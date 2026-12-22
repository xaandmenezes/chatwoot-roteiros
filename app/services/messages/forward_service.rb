class Messages::ForwardService
  FILE_TYPES = %w[image audio video file].freeze

  def self.available?(message)
    return false unless public_message?(message)
    return false if Ryze::OutboundDelivery.pending?(message) || message.historical_media_pending?

    message.attachments.empty? ? message.content.present? : supported_files?(message)
  end

  def self.public_message?(message)
    (message.incoming? || message.outgoing?) && message.text? && !message.private? && !message.deleted && !message.failed?
  end

  def self.supported_files?(message)
    message.attachments.all? { |file| FILE_TYPES.include?(file.file_type) && file.file.attached? }
  end

  def initialize(source, destination, user)
    @source = source
    @destination = destination
    @user = user
  end

  def perform(ids)
    load_messages(ids).each { |message| copy_message(message) }
  end

  private

  def load_messages(ids)
    messages = @source.messages.where(id: ids).order(:created_at, :id).lock.preload(attachments: { file_attachment: :blob }).to_a
    raise ActiveRecord::RecordInvalid, @source unless messages.size == ids.size && messages.all? { |message| self.class.available?(message) }

    messages
  end

  def copy_message(message)
    payload = { content: message.content, attachments: message.attachments.map { |attachment| attachment.file.blob } }
    copy = Messages::MessageBuilder.new(
      @user, @destination, payload, api_token_request: false, blob_reuse_actor: @user
    ).perform
    raise ActiveRecord::RecordInvalid, message unless copy&.persisted?
  end
end
