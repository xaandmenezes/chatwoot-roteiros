class Api::V1::Accounts::InternalChat::DraftsController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_channel, only: [:update, :destroy]

  def index
    drafts = Current.account.internal_chat_drafts.where(user: Current.user).order(updated_at: :desc)
    render json: { payload: drafts.map { |draft| draft_json(draft) } }
  end

  def update
    authorize @channel, :show?
    draft = @channel.drafts.find_or_initialize_by(
      account: Current.account,
      user: Current.user,
      parent_id: params[:parent_id].presence
    )
    draft.content = params.require(:content)
    draft.save!
    render json: draft_json(draft)
  end

  def destroy
    authorize @channel, :show?
    @channel.drafts.where(user: Current.user, parent_id: params[:parent_id].presence).destroy_all
    head :ok
  end

  private

  def set_channel
    @channel = find_channel
  end
end
