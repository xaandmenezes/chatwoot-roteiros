module ScheduledMessageCommon
  extend ActiveSupport::Concern
  include Rails.application.routes.url_helpers

  included do
    belongs_to :account
    belongs_to :inbox
    belongs_to :conversation
    belongs_to :author, polymorphic: true, optional: true

    has_one_attached :attachment, dependent: :detach

    before_validation :assign_account_timezone

    validates :account_id, :inbox_id, :conversation_id, presence: true
    validates :timezone, presence: true
    validates :hold_on_reply, inclusion: { in: [true, false] }
    validate :valid_timezone
    validate :content_or_template_or_attachment_present
    validate :conversation_consistency
    validate :validate_template_contract, if: :should_validate_template_contract?
  end

  def perform_lifecycle_update!(skip_future_validation: false, **attributes)
    previous_lifecycle = @allowing_lifecycle_update
    previous_future = @skip_future_scheduled_at_validation
    @allowing_lifecycle_update = true
    @skip_future_scheduled_at_validation = skip_future_validation
    update!(attributes)
  ensure
    @allowing_lifecycle_update = previous_lifecycle
    @skip_future_scheduled_at_validation = previous_future
  end

  private

  def assign_account_timezone
    if use_account_default_timezone?
      self.timezone = ScheduledMessages::TimezoneResolver.timezone_name(account: account, inbox: inbox)
    else
      canonical = canonical_timezone(timezone)
      self.timezone = canonical if canonical.present?
    end
  end

  def use_account_default_timezone?
    timezone.blank? || (new_record? && !timezone_came_from_user?)
  end

  def canonical_timezone(value)
    resolved = ActiveSupport::TimeZone[value]
    return nil if resolved.blank?

    name = resolved.tzinfo&.name || resolved.name
    name == 'Etc/UTC' ? ScheduledMessages::TimezoneResolver::DEFAULT_TIMEZONE : name
  end

  def valid_timezone
    return if timezone.blank? || ActiveSupport::TimeZone[timezone].present?

    errors.add(:timezone, I18n.t('errors.scheduled_messages.invalid_timezone', default: 'is not a valid timezone'))
  end

  def content_or_template_or_attachment_present
    return if content.present? || template_params.present? || attachment.attached?

    errors.add(:content, I18n.t('errors.scheduled_messages.content_required', default: 'Content, template, or attachment is required'))
  end

  def conversation_consistency
    return if conversation.blank?

    if account_id.present? && conversation.account_id != account_id
      errors.add(:conversation_id, I18n.t('errors.scheduled_messages.conversation_account_mismatch', default: 'must belong to the same account'))
    end
    return unless inbox_id.present? && conversation.inbox_id != inbox_id

    errors.add(:inbox_id, I18n.t('errors.scheduled_messages.conversation_inbox_mismatch', default: 'must match the conversation inbox'))
  end

  def should_validate_template_contract?
    return false if template_params.blank?

    new_record? || template_params_changed? || (!@allowing_lifecycle_update && status_changed? && active_delivery_state?)
  end

  def active_delivery_state?
    respond_to?(:pending?) ? pending? : active?
  end

  def validate_template_contract
    ScheduledMessages::TemplateContractValidator.validate(self)
  end

  def author_push_event_data
    return nil unless author.respond_to?(:push_event_data)

    author.is_a?(AgentBot) ? author.push_event_data(inbox) : author.push_event_data
  end

  def attachment_push_event_data
    return nil unless attachment.attached?

    url = url_for(attachment)
    {
      id: attachment.id,
      filename: attachment.filename.to_s,
      content_type: attachment.content_type,
      byte_size: attachment.byte_size,
      file_size: attachment.byte_size,
      data_url: url,
      file_url: url
    }
  end
end
