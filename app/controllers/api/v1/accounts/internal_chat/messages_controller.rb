class Api::V1::Accounts::InternalChat::MessagesController < Api::V1::Accounts::InternalChat::BaseController
  DEFAULT_LIMIT = 50
  MAX_LIMIT = 100

  before_action :set_channel
  before_action :set_message, only: [:update, :destroy]

  def index
    authorize @channel, :show?
    messages = load_messages
    render json: { payload: messages.map { |message| message_json(message) } }
  end

  def create
    authorize InternalChat::Message.new(account_id: Current.account.id, internal_chat_channel_id: @channel.id), :create?
    message = InternalChat::MessageCreateService.new(
      account: Current.account,
      channel: @channel,
      sender: Current.user,
      params: create_params
    ).perform
    render json: message_json(message), status: :created
  end

  def update
    authorize @message
    @message.update!(update_attributes)
    dispatch_message_event(Events::Types::INTERNAL_CHAT_MESSAGE_UPDATED, message: @message)
    render json: message_json(@message)
  end

  def destroy
    authorize @message
    message_id = @message.id
    parent_id = @message.parent_id
    @message.destroy!
    dispatch_message_event(Events::Types::INTERNAL_CHAT_MESSAGE_DELETED, message_id: message_id, parent_id: parent_id)
    head :ok
  end

  private

  def set_channel
    @channel = find_channel
  end

  def set_message
    @message = @channel.messages.find(params[:id])
  end

  def load_messages
    scope = @channel.messages.includes(:sender, :reactions, attachments: { file_attachment: :blob }, poll: { options: :votes })
    scope = params[:parent_id].present? ? scope.where(parent_id: params[:parent_id]) : scope.root_messages
    scope = apply_cursor(scope)
    scope.order(id: :asc).limit(resolved_limit)
  end

  def apply_cursor(scope)
    table = InternalChat::Message.arel_table
    scope = scope.where(table[:id].lt(params[:before_id].to_i)) if params[:before_id].present?
    scope = scope.where(table[:id].gt(params[:after_id].to_i)) if params[:after_id].present?
    scope
  end

  def resolved_limit
    requested = params[:limit].to_i
    return DEFAULT_LIMIT unless requested.positive?

    [requested, MAX_LIMIT].min
  end

  def create_params
    permitted = params.permit(:content, :parent_id, :echo_id, attachments: [], mentioned_user_ids: [])
    permitted[:poll] = poll_params if params[:poll].present?
    permitted
  end

  def poll_params
    raw_poll = params.require(:poll)
    permitted_poll = raw_poll.permit(:question, :multiple_choice, :public_results, :allow_revote, :expires_at, options: [])
    permitted_poll[:options] = raw_poll.permit(options: [:text])[:options] if permitted_poll[:options].blank? && raw_poll[:options].is_a?(Array)
    permitted_poll
  end

  def update_attributes
    content = params.require(:content)
    attributes = (@message.content_attributes || {}).dup
    attributes['edited_at'] = Time.current.iso8601
    conversation_ids = InternalChat::ConversationMentionService.extract_display_ids(content)
    attributes['conversation_mention_ids'] = conversation_ids
    { content: content, content_attributes: attributes }
  end

  def dispatch_message_event(event_name, **payload)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, channel: @channel, **payload)
  end
end
