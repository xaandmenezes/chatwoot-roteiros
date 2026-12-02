class Api::V1::Accounts::InternalChat::ReactionsController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_channel_and_message

  def create
    reaction = @message.reactions.find_or_initialize_by(user: Current.user, emoji: params.require(:emoji))
    authorize reaction
    reaction.save!
    dispatch_reaction_updated
    render json: { payload: reactions_json(@message.reactions.reload) }, status: :created
  end

  def destroy
    reaction = @message.reactions.find_by!(user: Current.user, emoji: params.require(:emoji))
    authorize reaction
    reaction.destroy!
    dispatch_reaction_updated
    render json: { payload: reactions_json(@message.reactions.reload) }
  end

  private

  def set_channel_and_message
    @channel = find_channel
    @message = @channel.messages.find(params[:message_id])
  end

  def dispatch_reaction_updated
    Rails.configuration.dispatcher.dispatch(
      Events::Types::INTERNAL_CHAT_REACTION_UPDATED,
      Time.zone.now,
      message: @message,
      channel: @channel
    )
  end
end
