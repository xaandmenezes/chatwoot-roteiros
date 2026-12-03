# == Schema Information
#
# Table name: recurring_scheduled_messages
#
#  id                  :bigint           not null, primary key
#  cancellation_reason :string
#  cancelled_at        :datetime
#  completed_at        :datetime
#  content             :text
#  hold_on_reply       :boolean          default(TRUE), not null
#  occurrences_sent    :integer          default(0), not null
#  recurrence_rule     :jsonb            default({}), not null
#  status              :integer          default("draft"), not null
#  template_params     :jsonb            default({}), not null
#  timezone            :string           default("UTC"), not null
#  created_at          :datetime         not null
#  updated_at          :datetime         not null
#  account_id          :bigint           not null
#  author_id           :bigint
#  author_type         :string
#  conversation_id     :bigint           not null
#  inbox_id            :bigint           not null
#
class RecurringScheduledMessage < ApplicationRecord
  include ScheduledMessageCommon

  FREQUENCIES = %w[daily weekly monthly yearly].freeze
  MONTHLY_TYPES = %w[day_of_month day_of_week].freeze
  END_TYPES = %w[never on_date after_count].freeze
  MONTHLY_WEEKS = [1, 2, 3, 4, 5, -1].freeze
  TERMINAL_STATUSES = %w[completed cancelled].freeze

  enum :status, { draft: 0, active: 1, completed: 2, cancelled: 3 }

  has_many :scheduled_messages, dependent: :destroy

  before_validation :normalize_recurrence_rule
  before_save :stamp_terminal_timestamps

  validate :validate_recurrence_rule
  validate :must_be_editable, on: :update

  scope :for_conversation, ->(conversation_id) { where(conversation_id: conversation_id) }

  def editable?
    draft? || active?
  end

  def recurrence_description(locale: I18n.locale)
    RecurringScheduledMessages::RecurrenceDescriptionService.new(
      recurrence_rule: recurrence_rule,
      locale: locale
    ).generate
  end

  def pending_scheduled_message
    if scheduled_messages.loaded?
      scheduled_messages.select { |sm| sm.pending? || sm.processing? }.min_by { |sm| sm.scheduled_at || sm.created_at }
    else
      scheduled_messages.where(status: [:pending, :processing]).order(scheduled_at: :asc, id: :asc).first
    end
  end

  def push_event_data
    core_push_event_data.merge(lifecycle_push_event_data).merge(
      pending_scheduled_message: pending_scheduled_message&.push_event_data,
      scheduled_messages: ordered_scheduled_messages.map(&:push_event_data)
    )
  end

  private

  def ordered_scheduled_messages
    return scheduled_messages.ordered_chronologically unless scheduled_messages.loaded?

    scheduled_messages.sort_by { |sm| [sm.scheduled_at || sm.created_at || Time.zone.at(0), sm.id || 0] }
  end

  def core_push_event_data
    {
      id: id, content: content, inbox_id: inbox_id, conversation_id: conversation&.display_id,
      account_id: account_id, status: status, template_params: template_params,
      recurrence_rule: recurrence_rule, recurrence_description: recurrence_description,
      occurrences_sent: occurrences_sent, hold_on_reply: hold_on_reply, timezone: timezone
    }
  end

  def lifecycle_push_event_data
    {
      cancellation_reason: cancellation_reason, cancelled_at: cancelled_at&.to_i,
      completed_at: completed_at&.to_i, author_id: author_id, author_type: author_type,
      author: author_push_event_data, attachment: attachment_push_event_data,
      created_at: created_at&.to_i, updated_at: updated_at&.to_i
    }
  end

  def normalize_recurrence_rule
    return unless recurrence_rule.is_a?(Hash)

    normalized = recurrence_rule.deep_stringify_keys
    normalized['interval'] = 1 unless normalized.key?('interval')
    normalized['end_type'] = 'never' if normalized['end_type'].blank? && !normalized.key?('end_type')
    self.recurrence_rule = normalized
  end

  def validate_recurrence_rule
    return add_rule_error('recurrence_rule_required', 'Recurrence rule is required') unless recurrence_rule.is_a?(Hash) && recurrence_rule.present?

    validate_frequency_and_interval
    validate_weekly_days if recurrence_rule['frequency'].to_s == 'weekly'
    validate_monthly_options if recurrence_rule['frequency'].to_s == 'monthly'
    validate_end_condition
  end

  def validate_frequency_and_interval
    unless FREQUENCIES.include?(recurrence_rule['frequency'].to_s)
      add_rule_error('invalid_frequency', 'Recurrence frequency must be daily, weekly, monthly, or yearly')
    end

    interval = parse_integer(recurrence_rule['interval'])
    return if interval&.positive?

    add_rule_error('invalid_interval', 'Recurrence interval must be at least 1')
  end

  def validate_weekly_days
    return unless recurrence_rule.key?('week_days')

    days = recurrence_rule['week_days']
    return if days.is_a?(Array) && days.all? { |d| valid_weekday?(d) }

    add_rule_error('invalid_week_days', 'Week days must be numbers between 0 and 6')
  end

  def validate_monthly_options
    monthly_type = recurrence_rule['monthly_type'].presence || 'day_of_month'
    return add_rule_error('invalid_monthly_type', 'Monthly recurrence type is invalid') unless MONTHLY_TYPES.include?(monthly_type.to_s)

    if monthly_type.to_s == 'day_of_week'
      validate_monthly_day_of_week
    elsif recurrence_rule['day_of_month'].present?
      day = parse_integer(recurrence_rule['day_of_month'])
      add_rule_error('invalid_day_of_month', 'Day of month must be between 1 and 31') unless day&.between?(1, 31)
    end
  end

  def validate_monthly_day_of_week
    if recurrence_rule.key?('monthly_week') && recurrence_rule['monthly_week'].present?
      week = parse_integer(recurrence_rule['monthly_week'])
      add_rule_error('invalid_monthly_week', 'Monthly week must be 1..5 or -1') unless MONTHLY_WEEKS.include?(week)
    end

    return unless recurrence_rule.key?('monthly_weekday') && !recurrence_rule['monthly_weekday'].nil?

    add_rule_error('invalid_monthly_weekday', 'Monthly weekday must be between 0 and 6') unless valid_weekday?(recurrence_rule['monthly_weekday'])
  end

  def validate_end_condition
    end_type = recurrence_rule['end_type'].to_s
    return add_rule_error('invalid_end_type', 'Recurrence end type must be never, on_date, or after_count') unless END_TYPES.include?(end_type)

    case end_type
    when 'after_count'
      count = parse_integer(recurrence_rule['end_count'])
      add_rule_error('invalid_end_count', 'Occurrence limit must be at least 1') unless count&.positive?
    when 'on_date'
      validate_end_date(recurrence_rule['end_date'])
    end
  end

  def validate_end_date(value)
    return add_rule_error('invalid_end_date', 'Recurrence end date must be a valid date') if value.blank?

    Date.iso8601(value.to_s)
  rescue ArgumentError
    add_rule_error('invalid_end_date', 'Recurrence end date must be a valid date')
  end

  def valid_weekday?(value)
    parsed = parse_integer(value)
    parsed&.between?(0, 6)
  end

  def parse_integer(value)
    RecurringScheduledMessages::RecurrenceCalculatorService.parse_integer(value)
  end

  def add_rule_error(key, default_message)
    errors.add(:recurrence_rule, I18n.t("errors.recurring_scheduled_messages.#{key}", default: default_message))
  end

  def must_be_editable
    return if @allowing_lifecycle_update
    return unless TERMINAL_STATUSES.include?(status_was)
    return if (changed - %w[occurrences_sent completed_at cancelled_at cancellation_reason updated_at]).empty? &&
              attachment_changes['attachment'].blank?

    errors.add(:base, I18n.t('errors.recurring_scheduled_messages.not_editable', default: 'Completed or cancelled series cannot be edited'))
  end

  def stamp_terminal_timestamps
    self.cancelled_at ||= Time.current if cancelled?
    self.completed_at ||= Time.current if completed?
  end
end
