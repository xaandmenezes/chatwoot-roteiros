class Api::V1::Accounts::Conversations::ScheduledMessagesController < Api::V1::Accounts::Conversations::BaseController
  include ScheduledMessagesConcern

  ALLOWED_USER_STATUSES = %w[draft pending].freeze
  CANCELLABLE_STATUSES = %w[pending held].freeze
  DELETABLE_STATUSES = %w[draft pending held failed cancelled].freeze
  RETRY_ERROR_KEYS = {
    not_failed: 'errors.scheduled_messages.retry_not_failed',
    message_not_found: 'errors.scheduled_messages.retry_message_not_found',
    ryze_retry_unavailable: 'errors.scheduled_messages.ryze_retry_unavailable',
    retry_unavailable: 'errors.scheduled_messages.retry_unavailable',
    delivery_failed: 'errors.scheduled_messages.delivery_failed'
  }.freeze

  before_action :set_scheduled_message, only: [:update, :destroy, :cancel, :retry]

  def index
    authorize @conversation.scheduled_messages.new(account: Current.account, inbox: @conversation.inbox, conversation: @conversation), :index?
    load_conversation_meta
    @scheduled_messages = @conversation.scheduled_messages
                                       .includes(:author, :conversation, :account, :inbox, attachment_attachment: :blob)
                                       .ordered_chronologically
  end

  def create
    @scheduled_message = build_scheduled_message
    authorize @scheduled_message, :create?

    attrs, error = extract_create_attributes
    return render_unprocessable(error) if error.present?

    @scheduled_message.assign_attributes(attrs)
    @scheduled_message.attachment = params[:attachment] if params[:attachment].present?
    @scheduled_message.save!

    enqueue_scheduled_message_job(@scheduled_message)
    dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_CREATED, scheduled_message: @scheduled_message, conversation: @conversation)
  end

  def update
    authorize @scheduled_message, :update?

    attrs, error = extract_update_attributes
    return render_unprocessable(error) if error.present?

    should_enqueue = false
    not_editable = false
    @scheduled_message.with_lock do
      unless @scheduled_message.editable?
        not_editable = true
        next
      end

      should_enqueue = apply_update!(attrs)
    end
    return render_unprocessable(I18n.t('errors.scheduled_messages.not_editable')) if not_editable

    enqueue_scheduled_message_job(@scheduled_message) if should_enqueue
    dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_UPDATED, scheduled_message: @scheduled_message, conversation: @conversation)
  end

  def destroy
    authorize @scheduled_message, :destroy?

    deleted_data = nil
    cannot_delete = false
    @scheduled_message.with_lock do
      unless DELETABLE_STATUSES.include?(@scheduled_message.status)
        cannot_delete = true
        next
      end

      deleted_data = deleted_scheduled_message_payload(@scheduled_message.id)
      @scheduled_message.destroy!
    end
    return render_unprocessable(I18n.t('errors.scheduled_messages.cannot_delete')) if cannot_delete

    dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_DELETED, scheduled_message_data: deleted_data, conversation: @conversation)
    head :no_content
  end

  def cancel
    authorize @scheduled_message, :cancel?

    cannot_cancel = false
    @scheduled_message.with_lock do
      unless CANCELLABLE_STATUSES.include?(@scheduled_message.status)
        cannot_cancel = true
        next
      end

      @scheduled_message.perform_lifecycle_update!(
        status: :cancelled,
        cancelled_at: Time.current,
        status_reason: params[:status_reason].presence
      )
    end
    return render_unprocessable(I18n.t('errors.scheduled_messages.cannot_cancel')) if cannot_cancel

    dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_UPDATED, scheduled_message: @scheduled_message, conversation: @conversation)
  end

  def retry
    authorize @scheduled_message, :retry?

    result = ScheduledMessages::RetryService.new(@scheduled_message).perform
    unless result[:ok]
      error_code = result[:error_code]
      message = retry_error_message(error_code, result[:scheduled_message])
      return render_unprocessable(message, error_code: error_code.to_s)
    end

    @scheduled_message = result[:scheduled_message]
  end

  private

  def set_scheduled_message
    @scheduled_message = @conversation.scheduled_messages.find(params[:id])
  end

  def build_scheduled_message
    @conversation.scheduled_messages.new(
      account: Current.account,
      inbox: @conversation.inbox,
      conversation: @conversation,
      author: current_author
    )
  end

  def extract_create_attributes
    extract_attributes(default_status: 'pending', fallback_timezone: nil)
  end

  def extract_update_attributes
    extract_attributes(default_status: nil, fallback_timezone: @scheduled_message.timezone)
  end

  def extract_attributes(default_status:, fallback_timezone:)
    attrs = base_scalar_attributes
    status, status_error = resolve_allowed_status(default_status, ALLOWED_USER_STATUSES, 'errors.scheduled_messages.invalid_status')
    return [nil, status_error] if status_error.present?

    attrs[:status] = status if status.present?
    merge_parsed_fields(attrs, timezone_override: attrs[:timezone].presence || fallback_timezone)
  end

  def merge_parsed_fields(attrs, timezone_override:)
    tp_state, tp_value = parse_json_object_param(:template_params, 'errors.scheduled_messages.template_params_invalid')
    return [nil, tp_value] if tp_state == :invalid

    attrs[:template_params] = tp_value if tp_state == :ok

    sa_state, sa_value = parse_scheduled_at_param(timezone_override: timezone_override)
    return [nil, sa_value] if sa_state == :invalid

    attrs[:scheduled_at] = sa_value if sa_state == :ok
    [attrs, nil]
  end

  def apply_update!(attrs)
    was_held = @scheduled_message.held?
    previous_scheduled_at = @scheduled_message.scheduled_at
    previous_status = @scheduled_message.status

    apply_status_transition_attributes(attrs, was_held)
    @scheduled_message.assign_attributes(attrs)
    sync_record_attachment(@scheduled_message)
    @scheduled_message.save!

    @scheduled_message.pending? &&
      (@scheduled_message.scheduled_at != previous_scheduled_at || previous_status != 'pending')
  end

  def apply_status_transition_attributes(attrs, was_held)
    should_promote = attrs[:status].blank? && (was_held || (@scheduled_message.draft? && attrs[:scheduled_at].present?))
    attrs[:status] = 'pending' if should_promote
    return unless was_held && attrs[:status] == 'pending'

    attrs.merge!(held_at: nil, held_by_message_id: nil, status_reason: nil)
  end

  def retry_error_message(error_code, scheduled_message)
    return scheduled_message.failure_reason if error_code == :delivery_failed && scheduled_message&.failure_reason.present?

    I18n.t(RETRY_ERROR_KEYS.fetch(error_code, 'errors.scheduled_messages.retry_unavailable'))
  end
end

Api::V1::Accounts::Conversations::ScheduledMessagesController.prepend_mod_with(
  'Api::V1::Accounts::Conversations::ScheduledMessagesController'
)
