class Api::V1::Accounts::Conversations::PsrAttributionController < Api::V1::Accounts::Conversations::BaseController
  def show
    render json: Psr::ConversationAttributionPresenter.new(@conversation).as_json
  end
end
