class Api::V1::Accounts::StickersController < Api::V1::Accounts::BaseController
  before_action :fetch_sticker, only: [:show, :update, :archive, :unarchive]
  before_action :check_authorization

  def index
    stickers = policy_scope(Sticker).search(params[:query])
    @stickers = filter_by_status(stickers).ordered.with_attached_file
  end

  def show; end

  def create
    @sticker = Current.account.stickers.create!(sticker_params.merge(created_by: Current.user))
  end

  def update
    @sticker.update!(sticker_params)
  end

  def archive
    @sticker.update!(archived_at: @sticker.archived_at || Time.current)
  end

  def unarchive
    @sticker.update!(archived_at: nil)
  end

  def update_settings
    attributes = {}
    attributes[:sticker_pack_name] = settings_params[:pack_name].presence if settings_params.key?(:pack_name)
    attributes[:sticker_pack_publisher] = settings_params[:pack_publisher].presence if settings_params.key?(:pack_publisher)
    Current.account.update!(attributes) if attributes.any?
  end

  private

  def fetch_sticker
    @sticker = Current.account.stickers.find(params[:id])
  end

  def check_authorization
    authorize(@sticker || Sticker)
  rescue Pundit::NotAuthorizedError => e
    log_handled_error(e)
    render json: { error: 'You are not authorized to do this action' }, status: :forbidden
  end

  def sticker_params
    params.require(:sticker).permit(:title, :category, :pack_name, :pack_publisher, :file)
  end

  def settings_params
    params.require(:sticker_settings).permit(:pack_name, :pack_publisher)
  end

  def filter_by_status(scope)
    case params[:status].presence
    when 'archived' then scope.archived
    when 'all' then scope
    else scope.active
    end
  end
end
