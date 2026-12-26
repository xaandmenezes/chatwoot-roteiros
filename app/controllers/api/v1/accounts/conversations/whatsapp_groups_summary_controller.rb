class Api::V1::Accounts::Conversations::WhatsappGroupsSummaryController < Api::V1::Accounts::BaseController
  def show
    summary = ::Conversations::WhatsappGroupsSummary.new(
      account: Current.account,
      user: Current.user
    ).perform
    render json: { payload: summary }
  end
end
