class Api::V1::Accounts::ViariFollowUpController < Api::V1::Accounts::BaseController
  before_action :ensure_dashboard_user

  def show
    service = Viari::FollowUpFunnelService.new(account: Current.account, user: Current.user)
    data = service.fetch(filter_params)
    response.headers['Cache-Control'] = 'no-store'
    render json: { ok: true, data: data }, status: :ok
  end

  def conversation_preview
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversation_id))
    service = Viari::FollowUpFunnelService.new(account: Current.account, user: Current.user)
    response.headers['Cache-Control'] = 'no-store'
    render json: { ok: true, data: service.conversation_preview(conversation) }, status: :ok
  end

  def send_message
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversationId))
    content = params.require(:mensagem).to_s.strip
    return render_empty_error if content.blank?

    service = Viari::FollowUpFunnelService.new(account: Current.account, user: Current.user)
    result = service.send_manual_message(
      conversation: conversation,
      content: content,
      private_note: params[:notaPrivada]
    )
    render json: { ok: true, data: result }, status: :ok
  end

  def dismiss
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversationId))
    dismissed = params.key?(:dismissed) ? ActiveModel::Type::Boolean.new.cast(params[:dismissed]) : true
    service = Viari::FollowUpFunnelService.new(account: Current.account, user: Current.user)
    result = service.set_dismissed(conversation: conversation, dismissed: dismissed, reason: params[:reason])
    render json: { ok: true, data: result }, status: :ok
  end

  private

  def ensure_dashboard_user
    head :forbidden if Current.user.blank?
  end

  def filter_params
    permitted = params.permit(
      :status, :inbox_id, :team_id, :assignee_id, :last_activity_before, :include_dismissed,
      :last_activity_after, :created_before, :created_after, :min_hours, :basis, :direction, :mode,
      :arrival_after, :arrival_before, :departure_after, :departure_before
    ).to_h.symbolize_keys
    permitted.merge(
      excluded_labels: parse_label_list(params[:excluded_labels]),
      included_labels: parse_label_list(params[:included_labels])
    )
  end

  def parse_label_list(raw)
    return [] if raw.blank?
    return raw if raw.is_a?(Array)

    raw.to_s.split(',').map(&:strip).compact_blank
  end

  def render_empty_error
    render json: { ok: false, error: { mensagem: 'Digite uma mensagem antes de enviar.' } },
           status: :unprocessable_entity
  end
end
