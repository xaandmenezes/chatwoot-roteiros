module ScheduledMessagesConcern
  extend ActiveSupport::Concern

  private

  def load_conversation_meta
    @timezone = ScheduledMessages::TimezoneResolver.timezone_name(account: Current.account, inbox: @conversation.inbox)
    @capabilities = ScheduledMessages::TransportCapabilities.for_conversation(@conversation)
  end

  def current_author
    Current.user || @resource
  end

  def base_scalar_attributes
    attrs = {}
    attrs[:content] = params[:content] if params.key?(:content)
    attrs[:timezone] = params[:timezone] if params[:timezone].present?
    attrs[:hold_on_reply] = parse_boolean_param(:hold_on_reply) if params.key?(:hold_on_reply)
    attrs
  end

  def resolve_allowed_status(default_status, allowed_statuses, error_key)
    return [default_status, nil] if params[:status].blank?

    status = params[:status].to_s
    return [status, nil] if allowed_statuses.include?(status)

    [nil, I18n.t(error_key)]
  end

  def deleted_scheduled_message_payload(scheduled_message_id)
    {
      id: scheduled_message_id,
      scheduled_message_id: scheduled_message_id,
      conversation_id: @conversation.display_id,
      inbox_id: @conversation.inbox_id,
      account_id: Current.account.id
    }
  end

  def parse_json_object_param(key, invalid_error_key)
    return [:absent, nil] unless params.key?(key)

    raw = params[key]
    return [:ok, {}] if raw.nil? || raw == '' || raw == 'null'
    return [:ok, params.permit(key => {})[key].to_h.deep_stringify_keys] if raw.is_a?(ActionController::Parameters)
    return [:ok, raw.deep_stringify_keys] if raw.is_a?(Hash)

    parse_json_string_object(raw, invalid_error_key)
  end

  def parse_json_string_object(raw, invalid_error_key)
    return [:invalid, I18n.t(invalid_error_key)] unless raw.is_a?(String)

    parsed = JSON.parse(raw)
    return [:ok, {}] if parsed.nil?
    return [:ok, parsed.deep_stringify_keys] if parsed.is_a?(Hash)

    [:invalid, I18n.t(invalid_error_key)]
  rescue JSON::ParserError
    [:invalid, I18n.t(invalid_error_key)]
  end

  def parse_scheduled_at_param(timezone_override: nil)
    return [:absent, nil] unless params.key?(:scheduled_at)

    raw = params[:scheduled_at]
    return [:ok, nil] if raw.blank?

    parsed = ScheduledMessages::TimezoneResolver.parse(
      raw,
      account: Current.account,
      inbox: @conversation.inbox,
      timezone: timezone_override
    )
    return [:invalid, I18n.t('errors.scheduled_messages.invalid_scheduled_at')] if parsed.nil?

    [:ok, parsed]
  end

  def parse_boolean_param(key)
    ActiveModel::Type::Boolean.new.cast(params[key])
  end

  def remove_attachment_requested?
    parse_boolean_param(:remove_attachment) == true
  end

  def sync_record_attachment(record)
    if params[:attachment].present?
      record.attachment = params[:attachment]
    elsif remove_attachment_requested? && record.attachment.attached?
      record.attachment.detach
    end
  end

  def render_unprocessable(message, extra = {})
    render json: { error: message, message: message }.merge(extra), status: :unprocessable_entity
  end

  def dispatch_scheduled_event(event_name, **payload)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, **payload)
  end

  def enqueue_scheduled_message_job(scheduled_message)
    return unless scheduled_message&.pending? && scheduled_message.scheduled_at.present?

    ScheduledMessages::SendScheduledMessageJob.set(wait_until: scheduled_message.scheduled_at).perform_later(scheduled_message.id)
  end
end
