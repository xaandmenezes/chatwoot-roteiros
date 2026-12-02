class InternalChat::MessageAttachment < ApplicationRecord
  include Rails.application.routes.url_helpers

  belongs_to :account
  belongs_to :message, class_name: 'InternalChat::Message', foreign_key: :internal_chat_message_id, inverse_of: :attachments

  has_one_attached :file

  enum :file_type, { image: 0, audio: 1, video: 2, file: 3 }

  validates :external_url, length: { maximum: Limits::URL_LENGTH_LIMIT }, allow_blank: true

  def file_url
    return url_for(file) if file.attached?

    external_url.to_s
  end

  def push_event_data
    {
      id: id,
      file_type: file_type,
      extension: extension,
      data_url: file_url,
      external_url: external_url,
      meta: meta,
      filename: file.attached? ? file.filename.to_s : nil,
      byte_size: file.attached? ? file.byte_size : nil,
      content_type: file.attached? ? file.content_type : nil
    }
  end
end
