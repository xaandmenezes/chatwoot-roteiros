class InternalChat::Channel < ApplicationRecord
  belongs_to :account
  belongs_to :category, class_name: 'InternalChat::Category', optional: true, inverse_of: :channels
  belongs_to :created_by, class_name: 'User', optional: true

  has_many :members, class_name: 'InternalChat::ChannelMember', foreign_key: :internal_chat_channel_id,
                     dependent: :destroy, inverse_of: :channel
  has_many :users, through: :members
  has_many :messages, class_name: 'InternalChat::Message', foreign_key: :internal_chat_channel_id,
                      dependent: :destroy, inverse_of: :channel
  has_many :drafts, class_name: 'InternalChat::Draft', foreign_key: :internal_chat_channel_id,
                    dependent: :destroy, inverse_of: :channel

  enum :channel_type, { public_channel: 0, private_channel: 1, direct_message: 2 }
  enum :status, { active: 0, archived: 1 }

  validates :name, presence: true, unless: :direct_message?
  validates :name, length: { maximum: 100 }, allow_blank: true
  validates :last_activity_at, presence: true

  before_validation :set_last_activity_at, on: :create

  scope :visible_to_user, lambda { |user|
    member_channel_ids = InternalChat::ChannelMember.where(user_id: user.id).select(:internal_chat_channel_id)
    where(channel_type: :public_channel).or(where(id: member_channel_ids))
  }

  def member?(user)
    return false if user.blank?

    members.exists?(user_id: user.id)
  end

  def admin_member?(user)
    return false if user.blank?

    members.exists?(user_id: user.id, role: :admin)
  end

  def membership_for(user)
    return nil if user.blank?

    members.find_by(user_id: user.id)
  end

  def unread_count_for(user)
    membership = membership_for(user)
    return 0 if membership.blank?

    scope = messages.where(parent_id: nil).where.not(sender_id: user.id)
    scope = scope.where(InternalChat::Message.arel_table[:created_at].gt(membership.last_read_at)) if membership.last_read_at.present?
    scope.count
  end

  def display_name_for(user)
    return name if name.present? || !direct_message?

    names = dm_display_participants(user).filter_map { |participant| participant.available_name.presence || participant.name.presence }
    names.join(', ').presence || I18n.t('internal_chat.direct_message_label')
  end

  def push_event_data
    data = {
      id: id,
      uuid: uuid,
      account_id: account_id,
      category_id: category_id,
      name: name,
      description: description,
      channel_type: channel_type,
      status: status,
      created_by_id: created_by_id,
      last_activity_at: last_activity_at,
      messages_count: messages_count
    }
    if direct_message?
      channel_members = members.loaded? ? members : members.includes(:user)
      data[:members] = channel_members.map { |member| { user_id: member.user_id, user: member.user&.push_event_data } }
    end
    data
  end

  private

  def dm_display_participants(user)
    participants = members.loaded? ? members.filter_map(&:user) : users.to_a
    other_participants = participants.reject { |participant| participant.id == user&.id }
    other_participants.presence || participants
  end

  def set_last_activity_at
    self.last_activity_at ||= Time.current
  end
end
