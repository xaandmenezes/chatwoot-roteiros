class Api::V1::Accounts::Conversations::StickerDeliveriesController < Api::V1::Accounts::Conversations::BaseController
  CONFLICT_ERROR_CODES = %w[sticker_archived sticker_changed sticker_attempt_mismatch].freeze

  before_action :ensure_user
  before_action :fetch_sticker

  def create
    @delivery = deliver
  rescue Stickers::Deliver::Error => e
    status = CONFLICT_ERROR_CODES.include?(e.code) ? :conflict : :unprocessable_entity
    render json: { error: e.code, message: I18n.t("stickers.errors.#{e.code}") }, status: status
  end

  private

  def deliver
    Stickers::Deliver.new(
      sticker: @sticker,
      conversation: @conversation,
      user: Current.user,
      params: delivery_params
    ).perform
  end

  def delivery_params
    params.require(:sticker_delivery).permit(:sticker_id, :attempt_key, :file_version, :in_reply_to)
  end

  def fetch_sticker
    @sticker = policy_scope(Sticker).find(delivery_params[:sticker_id])
    authorize(@sticker, :show?)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def ensure_user
    return if Current.user.is_a?(User)

    render_unauthorized('You are not authorized to do this action')
  end
end
