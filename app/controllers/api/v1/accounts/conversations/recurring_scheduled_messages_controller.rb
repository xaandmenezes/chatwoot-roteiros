class Api::V1::Accounts::Conversations::RecurringScheduledMessagesController < Api::V1::Accounts::Conversations::BaseController
  include ScheduledMessagesConcern

  ALLOWED_USER_STATUSES = %w[draft active].freeze
  PRELOAD_ASSOCIATIONS = [
    :author, :conversation, :account, :inbox,
    { attachment_attachment: :blob },
    { scheduled_messages: [:author, :conversation, :account, :inbox, { attachment_attachment: :blob }] }
  ].freeze

  before_action :set_recurring_scheduled_message, only: [:update, :destroy, :cancel]

  def index
    authorize build_recurring_scheduled_message, :index?
    load_conversation_meta
    @recurring_scheduled_messages = @conversation.recurring_scheduled_messages
                                                 .includes(PRELOAD_ASSOCIATIONS)
                                                 .order(id: :desc)
  end

  def create
    @recurring_scheduled_message = build_recurring_scheduled_message
    authorize @recurring_scheduled_message, :create?

    attrs, parsed_scheduled_at, error = extract_create_attributes
    return render_unprocessable(error) if error.present?

    initial_occurrence = create_series_with_initial_occurrence!(attrs, parsed_scheduled_at)
    after_series_created(initial_occurrence)
  end

  def update
    authorize @recurring_scheduled_message, :update?

    attrs, scheduled_at_state, parsed_scheduled_at, error = extract_update_attributes
    return render_unprocessable(error) if error.present?

    outcome = update_series_with_pending_occurrence!(attrs, scheduled_at_state, parsed_scheduled_at)
    return render_unprocessable(I18n.t('errors.recurring_scheduled_messages.not_editable')) if outcome[:not_editable]

    after_series_updated(outcome)
  end

  def destroy
    authorize @recurring_scheduled_message, :destroy?

    deleted_children, cannot_delete = destroy_series_with_lock!
    return render_unprocessable(I18n.t('errors.recurring_scheduled_messages.cannot_delete')) if cannot_delete

    deleted_children.each do |payload|
      dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_DELETED, scheduled_message_data: payload, conversation: @conversation)
    end
    head :no_content
  end

  def cancel
    authorize @recurring_scheduled_message, :cancel?

    cancelled_children, cannot_cancel = occurrence_sync_service.cancel!(reason: params[:cancellation_reason].presence)
    return render_unprocessable(I18n.t('errors.recurring_scheduled_messages.cannot_cancel')) if cannot_cancel

    after_series_cancelled(cancelled_children)
  end

  private

  def set_recurring_scheduled_message
    @recurring_scheduled_message = @conversation.recurring_scheduled_messages.find(params[:id])
  end

  def build_recurring_scheduled_message
    @conversation.recurring_scheduled_messages.new(
      account: Current.account,
      inbox: @conversation.inbox,
      conversation: @conversation,
      author: current_author
    )
  end

  def extract_create_attributes
    attrs, error = extract_common_attributes(default_status: 'active')
    return [nil, nil, error] if error.present?

    sa_state, parsed_scheduled_at = parse_scheduled_at_param(timezone_override: attrs[:timezone])
    return [nil, nil, parsed_scheduled_at] if sa_state == :invalid
    return [nil, nil, I18n.t('errors.recurring_scheduled_messages.scheduled_at_required')] if attrs[:status] == 'active' && parsed_scheduled_at.blank?

    [attrs, parsed_scheduled_at, nil]
  end

  def extract_update_attributes
    attrs, error = extract_common_attributes(default_status: nil)
    return [nil, :absent, nil, error] if error.present?

    timezone_for_parse = attrs[:timezone].presence || @recurring_scheduled_message.timezone
    sa_state, parsed_scheduled_at = parse_scheduled_at_param(timezone_override: timezone_for_parse)
    return [nil, :invalid, nil, parsed_scheduled_at] if sa_state == :invalid

    [attrs, sa_state, parsed_scheduled_at, nil]
  end

  def extract_common_attributes(default_status:)
    attrs = base_scalar_attributes
    status, status_error = resolve_allowed_status(
      default_status, ALLOWED_USER_STATUSES, 'errors.recurring_scheduled_messages.invalid_status'
    )
    return [nil, status_error] if status_error.present?

    attrs[:status] = status if status.present?
    merge_json_attributes(attrs)
  end

  def merge_json_attributes(attrs)
    tp_state, tp_value = parse_json_object_param(:template_params, 'errors.scheduled_messages.template_params_invalid')
    return [nil, tp_value] if tp_state == :invalid

    attrs[:template_params] = tp_value if tp_state == :ok

    rr_state, rr_value = parse_json_object_param(:recurrence_rule, 'errors.recurring_scheduled_messages.recurrence_rule_invalid')
    return [nil, rr_value] if rr_state == :invalid

    attrs[:recurrence_rule] = rr_value if rr_state == :ok
    [attrs, nil]
  end

  def create_series_with_initial_occurrence!(attrs, parsed_scheduled_at)
    initial_occurrence = nil
    ActiveRecord::Base.transaction do
      @recurring_scheduled_message.assign_attributes(attrs)
      @recurring_scheduled_message.attachment = params[:attachment] if params[:attachment].present?
      @recurring_scheduled_message.save!

      initial_occurrence = occurrence_sync_service.create_initial!(parsed_scheduled_at) if @recurring_scheduled_message.active?
    end
    initial_occurrence
  end

  def update_series_with_pending_occurrence!(attrs, scheduled_at_state, parsed_scheduled_at)
    outcome = { not_editable: false, occurrence: nil, occurrence_event: nil, enqueue: false }
    @recurring_scheduled_message.with_lock do
      unless @recurring_scheduled_message.editable?
        outcome[:not_editable] = true
        next
      end

      @recurring_scheduled_message.assign_attributes(attrs)
      sync_record_attachment(@recurring_scheduled_message)
      @recurring_scheduled_message.save!

      outcome.merge!(
        occurrence_sync_service.sync_pending!(
          scheduled_at_state: scheduled_at_state,
          scheduled_at: parsed_scheduled_at,
          remove_attachment: remove_attachment_requested?
        )
      )
    end
    outcome
  end

  def destroy_series_with_lock!
    deleted_children = []
    cannot_delete = false
    @recurring_scheduled_message.with_lock do
      if @recurring_scheduled_message.scheduled_messages.processing.exists?
        cannot_delete = true
        next
      end

      deleted_children = @recurring_scheduled_message.scheduled_messages.pluck(:id).map { |id| deleted_scheduled_message_payload(id) }
      @recurring_scheduled_message.destroy!
    end
    [deleted_children, cannot_delete]
  end

  def occurrence_sync_service
    RecurringScheduledMessages::OccurrenceSyncService.new(@recurring_scheduled_message)
  end

  def after_series_created(initial_occurrence)
    reload_preloaded_series!
    if initial_occurrence.present?
      enqueue_scheduled_message_job(initial_occurrence)
      dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_CREATED, scheduled_message: initial_occurrence, conversation: @conversation)
    end
    dispatch_series_event(Events::Types::RECURRING_SCHEDULED_MESSAGE_CREATED)
  end

  def after_series_updated(outcome)
    reload_preloaded_series!
    if outcome[:occurrence].present?
      enqueue_scheduled_message_job(outcome[:occurrence]) if outcome[:enqueue]
      dispatch_scheduled_event(outcome[:occurrence_event], scheduled_message: outcome[:occurrence], conversation: @conversation)
    end
    dispatch_series_event(Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED)
  end

  def after_series_cancelled(cancelled_children)
    reload_preloaded_series!
    cancelled_children.each do |child|
      dispatch_scheduled_event(Events::Types::SCHEDULED_MESSAGE_UPDATED, scheduled_message: child, conversation: @conversation)
    end
    dispatch_series_event(Events::Types::RECURRING_SCHEDULED_MESSAGE_UPDATED)
  end

  def dispatch_series_event(event_name)
    dispatch_scheduled_event(event_name, recurring_scheduled_message: @recurring_scheduled_message, conversation: @conversation)
  end

  def reload_preloaded_series!
    @recurring_scheduled_message = @conversation.recurring_scheduled_messages
                                                .includes(PRELOAD_ASSOCIATIONS)
                                                .find(@recurring_scheduled_message.id)
  end
end

Api::V1::Accounts::Conversations::RecurringScheduledMessagesController.prepend_mod_with(
  'Api::V1::Accounts::Conversations::RecurringScheduledMessagesController'
)
