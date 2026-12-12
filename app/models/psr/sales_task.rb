class Psr::SalesTask < ApplicationRecord
  self.table_name = 'psr_sales_tasks'

  DEFAULT_TIME_ZONE = 'America/Sao_Paulo'.freeze

  belongs_to :account
  belongs_to :user
  belongs_to :created_by, class_name: 'User', optional: true
  belongs_to :conversation, optional: true
  belongs_to :contact, optional: true

  has_many :notifications, as: :primary_actor, dependent: :destroy_async

  enum :status, { pending: 0, completed: 1, cancelled: 2 }

  before_validation :sync_contact_from_conversation
  before_save :reset_notified_at_if_rescheduled
  before_save :sync_completed_at

  validates :account_id, :user_id, :due_at, presence: true
  validates :title, presence: true, length: { maximum: 255 }
  validate :conversation_or_contact_present
  validate :conversation_belongs_to_account
  validate :contact_belongs_to_account
  validate :user_belongs_to_account

  scope :ordered_by_due, -> { order(due_at: :asc, id: :asc) }
  scope :visible_to, lambda { |user, account|
    return none if user.blank? || account.blank? || !user.is_a?(User)
    return none unless AccountUser.exists?(account_id: account.id, user_id: user.id)

    visible_conversation_ids = Conversations::PermissionFilterService.new(
      account.conversations,
      user,
      account
    ).perform.select(:id)

    base = where(account_id: account.id, user_id: user.id)
    base.where(conversation_id: nil).or(base.where(conversation_id: visible_conversation_ids))
  }

  def overdue?(now = Time.current)
    pending? && due_at.present? && due_at < now
  end

  def bucket(now: Time.current, time_zone: nil)
    return status unless pending?
    return 'overdue' if due_at < now

    end_of_today = now.in_time_zone(resolve_time_zone(time_zone)).end_of_day
    due_at <= end_of_today ? 'today' : 'upcoming'
  end

  def push_event_data
    {
      id: id,
      title: title,
      due_at: due_at&.iso8601,
      status: status,
      is_overdue: overdue?,
      contact_id: contact_id,
      contact_name: contact&.name,
      contact_thumbnail: contact&.avatar_url,
      conversation_id: conversation&.display_id,
      inbox_id: conversation&.inbox_id
    }
  end

  private

  def resolve_time_zone(time_zone)
    tz_name = time_zone.presence || account&.reporting_timezone.presence || DEFAULT_TIME_ZONE
    ActiveSupport::TimeZone[tz_name] || ActiveSupport::TimeZone['UTC']
  end

  def sync_contact_from_conversation
    self.title = title.to_s.strip.presence
    self.contact_id ||= conversation&.contact_id
    self.account_id ||= resolved_account_id
    self.metadata = {} unless metadata.is_a?(Hash)
  end

  def resolved_account_id
    conversation&.account_id || contact&.account_id
  end

  def reset_notified_at_if_rescheduled
    return unless will_save_change_to_due_at? && pending? && due_at.present? && due_at > Time.current

    self.notified_at = nil
  end

  def sync_completed_at
    return unless will_save_change_to_status?

    if completed?
      self.completed_at ||= Time.current
    elsif pending?
      self.completed_at = nil
    end
  end

  def conversation_or_contact_present
    return if conversation_id.present? || contact_id.present?

    errors.add(:base, 'must reference a conversation or contact')
  end

  def conversation_belongs_to_account
    return if conversation.blank? || account_id.blank?
    return if conversation.account_id == account_id

    errors.add(:conversation_id, 'must belong to the same account')
  end

  def contact_belongs_to_account
    return if contact.blank? || account_id.blank?
    return if contact.account_id == account_id

    errors.add(:contact_id, 'must belong to the same account')
  end

  def user_belongs_to_account
    return if user_id.blank? || account_id.blank?
    return if AccountUser.exists?(account_id: account_id, user_id: user_id)

    errors.add(:user_id, 'must belong to the same account')
  end
end
