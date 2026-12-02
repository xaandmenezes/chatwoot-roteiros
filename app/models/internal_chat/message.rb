class InternalChat::Message < ApplicationRecord
  belongs_to :account
  belongs_to :channel, class_name: 'InternalChat::Channel', foreign_key: :internal_chat_channel_id,
                       counter_cache: :messages_count, inverse_of: :messages
  belongs_to :sender, class_name: 'User', optional: true
  belongs_to :parent, class_name: 'InternalChat::Message', optional: true,
                      counter_cache: :replies_count, inverse_of: :replies

  has_many :replies, class_name: 'InternalChat::Message', foreign_key: :parent_id,
                     dependent: :destroy, inverse_of: :parent
  has_many :attachments, class_name: 'InternalChat::MessageAttachment', foreign_key: :internal_chat_message_id,
                         dependent: :destroy, inverse_of: :message
  has_many :reactions, class_name: 'InternalChat::Reaction', foreign_key: :internal_chat_message_id,
                       dependent: :destroy, inverse_of: :message
  has_one :poll, class_name: 'InternalChat::Poll', foreign_key: :internal_chat_message_id,
                 dependent: :destroy, inverse_of: :message

  enum :content_type, { text: 0, poll: 1, system: 2 }

  validates :sender_id, presence: true, on: :create, unless: :system?

  after_create_commit :touch_channel_activity

  scope :root_messages, -> { where(parent_id: nil) }

  def push_event_data
    {
      id: id,
      channel_id: internal_chat_channel_id,
      account_id: account_id,
      content: content,
      content_type: content_type,
      content_attributes: content_attributes,
      parent_id: parent_id,
      replies_count: replies_count,
      echo_id: echo_id,
      created_at: created_at,
      updated_at: updated_at,
      sender: sender&.push_event_data
    }
  end

  private

  def touch_channel_activity
    channel.update!(last_activity_at: created_at)
  end
end
