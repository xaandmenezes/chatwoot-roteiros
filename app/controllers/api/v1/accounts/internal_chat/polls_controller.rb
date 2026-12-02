class Api::V1::Accounts::InternalChat::PollsController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_poll

  def vote
    authorize @poll, :vote?
    InternalChat::PollVoteService.new(poll: @poll, user: Current.user).vote(vote_option_ids)
    render json: poll_json(@poll.reload)
  rescue InternalChat::PollVoteService::VoteError => e
    render_could_not_create_error(e.message)
  end

  def withdraw_vote
    authorize @poll, :withdraw_vote?
    InternalChat::PollVoteService.new(poll: @poll, user: Current.user).withdraw(option_id: params[:option_id])
    render json: poll_json(@poll.reload)
  rescue InternalChat::PollVoteService::VoteError => e
    render_could_not_create_error(e.message)
  end

  private

  def set_poll
    @poll = InternalChat::Poll
            .joins(:message)
            .where(internal_chat_messages: { account_id: Current.account.id })
            .includes(options: :votes)
            .find(params[:id])
  end

  def vote_option_ids
    ids = Array(params[:option_ids])
    ids << params[:option_id] if params[:option_id].present?
    ids
  end
end
