class Api::V1::Accounts::InternalChat::ChannelMembersController < Api::V1::Accounts::InternalChat::BaseController
  before_action :set_channel

  def index
    authorize @channel, :show?
    members = @channel.members.includes(:user)
    render json: { payload: members.map { |member| member_json(member) } }
  end

  def create
    authorize @channel, :manage_members?
    user_ids = validated_target_user_ids
    user_ids.each do |user_id|
      @channel.members.find_or_create_by!(user_id: user_id) do |member|
        member.role = resolved_role
      end
    end
    dispatch_member_event(Events::Types::INTERNAL_CHAT_MEMBER_ADDED, user_ids: user_ids)
    render json: channel_json(@channel.reload), status: :created
  end

  def destroy
    authorize @channel, :manage_members?
    membership = @channel.members.find_by!(user_id: params[:user_id])
    removed_token = membership.user.pubsub_token
    membership.destroy!
    dispatch_member_event(
      Events::Types::INTERNAL_CHAT_MEMBER_REMOVED,
      user_id: membership.user_id,
      removed_user_token: removed_token
    )
    head :ok
  end

  private

  def set_channel
    @channel = find_channel
  end

  def validated_target_user_ids
    requested = Array(params[:user_ids]).map(&:to_i)
    requested << params[:user_id].to_i if params[:user_id].present?
    requested = requested.uniq.select(&:positive?)
    raise ActiveRecord::RecordNotFound, I18n.t('errors.internal_chat.invalid_member') if requested.empty?

    valid_ids = Current.account.account_users.where(user_id: requested).pluck(:user_id)
    raise ActiveRecord::RecordNotFound, I18n.t('errors.internal_chat.invalid_member') if valid_ids.size != requested.size

    valid_ids
  end

  def resolved_role
    params[:role].to_s == 'admin' ? :admin : :member
  end

  def dispatch_member_event(event_name, **payload)
    Rails.configuration.dispatcher.dispatch(event_name, Time.zone.now, channel: @channel, **payload)
  end
end
