class Api::V1::Accounts::InternalChat::ChannelsController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_channel, only: [:show, :update, :destroy, :join, :leave, :mark_read, :preferences, :typing]

  def index
    authorize InternalChat::Channel
    ensure_default_channel_present
    channels = filtered_channels
    render json: { payload: channels.map { |channel| channel_json(channel) } }
  end

  def show
    authorize @channel
    render json: channel_json(@channel)
  end

  def create
    authorize InternalChat::Channel
    channel = InternalChat::ChannelCreateService.new(
      account: Current.account,
      user: Current.user,
      params: create_params
    ).perform
    render json: channel_json(channel), status: :created
  end

  def dm
    authorize InternalChat::Channel, :create?
    channel = InternalChat::DirectMessageService.new(
      account: Current.account,
      user: Current.user,
      user_ids: dm_user_ids
    ).perform
    render json: channel_json(channel)
  end

  def update
    authorize @channel
    @channel.update!(update_attributes)
    dispatch_channel_event(Events::Types::INTERNAL_CHAT_CHANNEL_UPDATED, channel: @channel)
    render json: channel_json(@channel)
  end

  def destroy
    authorize @channel
    channel_data = @channel.push_event_data
    recipient_tokens = deletion_recipient_tokens(@channel)
    @channel.destroy!
    dispatch_channel_event(
      Events::Types::INTERNAL_CHAT_CHANNEL_DELETED,
      account: Current.account,
      channel_data: channel_data,
      recipient_tokens: recipient_tokens
    )
    head :ok
  end

  def join
    authorize @channel
    @channel.members.find_or_create_by!(user: Current.user) do |member|
      member.last_read_at = Time.current
    end
    dispatch_channel_event(Events::Types::INTERNAL_CHAT_MEMBER_ADDED, channel: @channel, user_ids: [Current.user.id])
    render json: channel_json(@channel.reload)
  end

  def leave
    authorize @channel
    membership = @channel.membership_for(Current.user)
    membership&.destroy!
    dispatch_channel_event(
      Events::Types::INTERNAL_CHAT_MEMBER_REMOVED,
      channel: @channel,
      user_id: Current.user.id,
      removed_user_token: Current.user.pubsub_token
    )
    head :ok
  end

  def mark_read
    authorize @channel
    membership = @channel.members.find_or_create_by!(user: Current.user)
    membership.update!(last_read_at: Time.current)
    render json: channel_json(@channel.reload)
  end

  def preferences
    authorize @channel
    membership = @channel.membership_for(Current.user)
    membership.update!(preference_params)
    render json: channel_json(@channel.reload)
  end

  def typing
    authorize @channel
    raw_typing = params.key?(:typing) ? params[:typing] : params[:is_typing]
    is_typing = ActiveModel::Type::Boolean.new.cast(raw_typing)
    dispatch_channel_event(
      Events::Types::INTERNAL_CHAT_TYPING,
      channel: @channel,
      user: Current.user,
      is_typing: is_typing != false
    )
    head :ok
  end

  private

  def set_channel
    @channel = find_channel(params[:id])
  end

  def ensure_default_channel_present
    return if Current.account.internal_chat_channels.exists?

    InternalChat::DefaultChannelSetupService.new(account: Current.account).perform
  end

  def filtered_channels
    scope = policy_scope(InternalChat::Channel).includes(members: :user).order(last_activity_at: :desc)
    return scope if params[:status] == 'all'
    return scope.archived if params[:status] == 'archived'

    scope.active
  end

  def create_params
    params.permit(:name, :description, :channel_type, :category_id, member_ids: [])
  end

  def dm_user_ids
    ids = Array(params[:user_ids])
    ids << params[:user_id] if params[:user_id].present?
    ids
  end

  def update_attributes
    permitted = params.permit(:name, :description, :category_id, :status).to_h
    Current.account.internal_chat_categories.find(permitted['category_id']) if permitted['category_id'].present?
    permitted
  end

  def preference_params
    params.permit(:muted, :favorited, :hidden)
  end

  def deletion_recipient_tokens(channel)
    if channel.public_channel?
      Current.account.users.pluck(:pubsub_token).compact.uniq
    else
      channel.users.pluck(:pubsub_token).compact.uniq
    end
  end

  def dispatch_channel_event(event_name, **payload)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, **payload)
  end
end
