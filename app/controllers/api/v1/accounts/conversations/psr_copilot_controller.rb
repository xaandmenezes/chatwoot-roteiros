class Api::V1::Accounts::Conversations::PsrCopilotController < Api::V1::Accounts::Conversations::BaseController
  MAX_PRIVATE_NOTE_CHARS = 10_000

  before_action :ensure_dashboard_user

  def show
    render json: {
      enabled: copilot_enabled?,
      threads: thread_store.list,
      context_hints: {
        contact_dates: Psr::TravelDates::DateNormalizer.contact_dates(@conversation.contact),
        has_viari_link: viari_context_service.linked_hint?
      }
    }
  end

  def create_message
    result = Psr::Copilot::ChatService.new(conversation: @conversation, user: Current.user).call(
      message: message_params[:message],
      thread_id: message_params[:thread_id],
      quick_action: message_params[:quick_action]
    )

    render json: result
  rescue ArgumentError => e
    render json: { error: 'invalid_message', message: e.message }, status: :unprocessable_entity
  rescue Psr::Ai::Client::NotConfiguredError
    render json: { error: 'not_configured' }, status: :unprocessable_entity
  rescue Psr::Ai::Client::RequestError => e
    render json: { error: 'request_failed', message: e.message }, status: :bad_gateway
  end

  def destroy_thread
    deleted = thread_store.delete(params[:thread_id])
    return head :not_found unless deleted

    render json: { status: 'deleted', thread_id: params[:thread_id] }
  end

  def create_private_note
    content = note_params[:content].to_s.strip
    return render json: { error: 'blank_content' }, status: :unprocessable_entity if content.blank?

    note_builder_params = ActionController::Parameters.new(
      content: content.truncate(MAX_PRIVATE_NOTE_CHARS),
      private: true,
      message_type: 'outgoing'
    )
    message = Messages::MessageBuilder.new(Current.user, @conversation, note_builder_params).perform

    render json: {
      status: 'created',
      message: {
        id: message.id,
        content: message.content,
        private: message.private?
      }
    }, status: :created
  end

  private

  def ensure_dashboard_user
    head :forbidden unless dashboard_user?
  end

  def copilot_enabled?
    Psr::Ai::Settings.new(Current.account).configured_for?(Psr::Copilot::ChatService::FEATURE)
  end

  def thread_store
    @thread_store ||= Psr::Copilot::ThreadStore.new(account: Current.account, conversation: @conversation, user: Current.user)
  end

  def viari_context_service
    @viari_context_service ||= Psr::Copilot::ViariContextService.new(conversation: @conversation, user: Current.user)
  end

  def message_params
    params.permit(:message, :thread_id, :quick_action)
  end

  def note_params
    params.permit(:content)
  end
end
