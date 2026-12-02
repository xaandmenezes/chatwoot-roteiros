class Api::V1::Accounts::InternalChat::BaseController < Api::V1::Accounts::BaseController
  include InternalChat::Serializers

  around_action :handle_internal_chat_authorization

  private

  def handle_internal_chat_authorization
    yield
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: I18n.t('errors.internal_chat.not_authorized') }, status: :forbidden
  end

  def find_channel(id = params[:channel_id])
    Current.account.internal_chat_channels.find(id)
  end
end
