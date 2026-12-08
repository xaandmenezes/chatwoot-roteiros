# == Schema Information
#
# Table name: scheduled_messages
#
#  id                             :bigint           not null, primary key
#  attempts_count                 :integer          default(0), not null
#  cancelled_at                   :datetime
#  content                        :text
#  failed_at                      :datetime
#  failure_reason                 :text
#  held_at                        :datetime
#  hold_on_reply                  :boolean          default(TRUE), not null
#  next_occurrence_created_at     :datetime
#  processing_started_at          :datetime
#  scheduled_at                   :datetime
#  sent_at                        :datetime
#  status                         :integer          default("draft"), not null
#  status_reason                  :string
#  template_params                :jsonb            default({}), not null
#  timezone                       :string           default("UTC"), not null
#  created_at                     :datetime         not null
#  updated_at                     :datetime         not null
#  account_id                     :bigint           not null
#  author_id                      :bigint
#  author_type                    :string
#  conversation_id                :bigint           not null
#  held_by_message_id             :bigint
#  inbox_id                       :bigint           not null
#  message_id                     :bigint
#  recurring_scheduled_message_id :bigint
#
class ScheduledMessage < ApplicationRecord
  include ScheduledMessageCommon

  EDITABLE_STATUSES = %w[draft pending held].freeze
  LIFECYCLE_ONLY_ATTRIBUTES = %w[
    attempts_count processing_started_at sent_at failed_at held_at cancelled_at
    failure_reason status_reason next_occurrence_created_at message_id
    held_by_message_id updated_at
  ].freeze

  enum :status, { draft: 0, pending: 1, processing: 2, sent: 3, failed: 4, held: 5, cancelled: 6 }

  belongs_to :message, optional: true
  belongs_to :recurring_scheduled_message, optional: true
  belongs_to :held_by_message, class_name: 'Message', optional: true

  before_validation :process_message_variables, if: :should_process_message_variables?
  before_save :stamp_cancelled_at

  validates :scheduled_at, presence: true, unless: :draft?
  validate :scheduled_at_must_be_in_future, if: :validate_future_scheduled_at?
  validate :must_be_editable, on: :update

  scope :due_for_sending, lambda {
    pending
      .where(scheduled_at: ..Time.current)
      .joins(:conversation)
      .merge(Conversation.where(status: [:open, :pending]))
  }
  scope :stuck_in_processing, lambda { |cutoff = 5.minutes.ago|
    processing
      .where(message_id: nil)
      .where(processing_started_at: nil)
      .or(processing.where(message_id: nil).where(processing_started_at: ...cutoff))
  }
  scope :for_conversation, ->(conversation_id) { where(conversation_id: conversation_id) }
  scope :ordered_chronologically, lambda {
    coalesce = Arel::Nodes::NamedFunction.new('COALESCE', [arel_table[:scheduled_at], arel_table[:created_at]])
    order(coalesce.asc, id: :asc)
  }

  def due_for_sending?
    pending? && scheduled_at.present? && scheduled_at <= Time.current && %w[open pending].include?(conversation&.status)
  end

  def editable?
    EDITABLE_STATUSES.include?(status)
  end

  def push_event_data
    core_push_event_data.merge(lifecycle_push_event_data)
  end

  private

  def core_push_event_data
    {
      id: id,
      content: content,
      inbox_id: inbox_id,
      conversation_id: conversation&.display_id,
      account_id: account_id,
      status: status,
      scheduled_at: scheduled_at&.to_i,
      scheduled_at_iso: ScheduledMessages::TimezoneResolver.format_iso(scheduled_at, account: account, inbox: inbox, timezone: timezone),
      timezone: timezone,
      template_params: template_params,
      author_id: author_id,
      author_type: author_type,
      author: author_push_event_data,
      message_id: message_id,
      recurring_scheduled_message_id: recurring_scheduled_message_id,
      hold_on_reply: hold_on_reply,
      attachment: attachment_push_event_data
    }
  end

  def lifecycle_push_event_data
    {
      attempts_count: attempts_count,
      failure_reason: failure_reason,
      status_reason: status_reason,
      held_by_message_id: held_by_message_id,
      sent_at: sent_at&.to_i,
      failed_at: failed_at&.to_i,
      held_at: held_at&.to_i,
      cancelled_at: cancelled_at&.to_i,
      created_at: created_at&.to_i,
      updated_at: updated_at&.to_i
    }
  end

  def should_process_message_variables?
    content_changed? && content.present? && template_params.blank? && conversation.present?
  end

  def process_message_variables
    modified_content = content.gsub(/`(.*?)`/m, '{% raw %}`\\1`{% endraw %}')
    self.content = Liquid::Template.parse(modified_content).render(liquid_drops)
  rescue Liquid::Error
    nil
  end

  def liquid_drops
    {
      'contact' => ContactDrop.new(conversation.contact),
      'conversation' => ConversationDrop.new(conversation),
      'inbox' => InboxDrop.new(inbox || conversation.inbox),
      'account' => AccountDrop.new(account || conversation.account)
    }
  end

  def validate_future_scheduled_at?
    return false if @skip_future_scheduled_at_validation

    pending? && scheduled_at.present? && (new_record? || scheduled_at_changed? || status_changed?)
  end

  def scheduled_at_must_be_in_future
    return if scheduled_at > Time.current

    errors.add(:scheduled_at, I18n.t('errors.scheduled_messages.scheduled_at_in_past', default: 'must be in the future'))
  end

  def must_be_editable
    return if @allowing_lifecycle_update
    return if EDITABLE_STATUSES.include?(status_was)
    return if valid_direct_lifecycle_update?

    errors.add(:base, I18n.t('errors.scheduled_messages.not_editable', default: 'Scheduled message can no longer be edited'))
  end

  def valid_direct_lifecycle_update?
    return false if attachment_changes['attachment'].present?

    non_lifecycle = changed - LIFECYCLE_ONLY_ATTRIBUTES
    return true if non_lifecycle.empty?

    non_lifecycle == ['status'] && status_was == 'processing' && %w[sent failed held cancelled].include?(status)
  end

  def stamp_cancelled_at
    self.cancelled_at ||= Time.current if cancelled?
  end
end
