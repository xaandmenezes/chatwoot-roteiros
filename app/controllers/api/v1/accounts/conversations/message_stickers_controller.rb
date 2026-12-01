class Api::V1::Accounts::Conversations::MessageStickersController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_user
  before_action :check_authorization
  before_action :fetch_message

  def create
    @sticker = Stickers::SaveFromMessage.new(
      account: Current.account,
      conversation: @conversation,
      message: @message,
      user: Current.user,
      params: sticker_params
    ).perform
    render 'api/v1/accounts/stickers/show', status: :created
  rescue Stickers::SaveFromMessage::Error => e
    render json: { error: e.code, message: I18n.t("stickers.errors.#{e.code}") }, status: :unprocessable_entity
  end

  private

  def fetch_message
    @message = @conversation.messages.find(params[:id])
  end

  def check_authorization
    authorize(Sticker, :create?)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def sticker_params
    params.require(:sticker).permit(:title, :category, :pack_name, :pack_publisher)
  end

  def ensure_user
    return if Current.user.is_a?(User)

    render_unauthorized('You are not authorized to do this action')
  end
end
