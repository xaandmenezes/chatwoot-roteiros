class Api::V1::Accounts::InternalChat::SearchController < Api::V1::Accounts::InternalChat::BaseController
  def index
    results = InternalChat::SearchService.new(
      account: Current.account,
      user: Current.user,
      query: params[:q] || params[:query],
      channel_id: params[:channel_id],
      limit: params[:limit]
    ).perform

    render json: {
      payload: {
        channels: results[:channels].map { |channel| channel_json(channel) },
        messages: results[:messages].map { |message| message_json(message) }
      }
    }
  end
end
