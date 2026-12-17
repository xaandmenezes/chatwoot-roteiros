class RoomChannel < ApplicationCable::Channel
  include HmacConcern

  def subscribed
    # TODO: should we only do ensure stream  if current account is present?
    # for now going ahead with guard clauses in update_subscription and broadcast_presence
    return reject unless current_user

    current_account
    ensure_stream
    update_subscription
    broadcast_presence
    wake_pilot_assignment
  end

  def update_presence(data = nil)
    if agent_idle?(data)
      ::OnlineStatusTracker.mark_idle_offline(@current_account.id, @current_user.id)
      broadcast_presence
      return
    end

    restored = @current_account.present? && @current_user.is_a?(User) &&
               ::OnlineStatusTracker.restore_from_idle(@current_account.id, @current_user.id)
    update_subscription
    broadcast_presence
    wake_pilot_assignment if restored
  end

  private

  def wake_pilot_assignment
    return unless @current_account && @current_user.is_a?(User)

    AutoAssignment::PilotAssignmentService.wake_for_user(account_id: @current_account.id, user_id: @current_user.id)
  end

  def agent_idle?(data)
    return false unless @current_account.present? && @current_user.is_a?(User)

    idle_seconds = Psr::AgentInactivityPolicy.parse_idle_seconds(data)
    Psr::AgentInactivityPolicy.idle?(idle_seconds: idle_seconds)
  end

  def broadcast_presence
    return if @current_account.blank?

    data = { account_id: @current_account.id, users: ::OnlineStatusTracker.get_available_users(@current_account.id) }
    if @current_user.is_a? User
      data[:contacts] = ::OnlineStatusTracker.get_available_contacts(@current_account.id)
      data[:work_preferences] = work_preferences
    end
    ActionCable.server.broadcast(pubsub_token, { event: 'presence.update', data: data })
  end

  def work_preferences
    @current_user.account_users.find_by!(account_id: @current_account.id).slice(:accepts_conversations, :accepts_calls)
  end

  def ensure_stream
    stream_from pubsub_token
    stream_from "account_#{@current_account.id}" if @current_account.present? && @current_user.is_a?(User)
  end

  def update_subscription
    return if @current_account.blank?

    ::OnlineStatusTracker.update_presence(@current_account.id, @current_user.class.name, @current_user.id)
  end

  def pubsub_token
    @pubsub_token ||= params[:pubsub_token]
  end

  def current_user
    @current_user ||= if params[:user_id].blank?
                        contact_user
                      else
                        User.find_by!(pubsub_token: pubsub_token, id: params[:user_id])
                      end
  end

  def contact_user
    binding = ContactInbox.find_by!(pubsub_token: pubsub_token)
    return binding.contact unless binding.inbox_id == Conversations::AssignmentAccess.inbox_id

    @contact = binding.contact
    @inbox = binding.inbox
    @contact if hmac_verified?
  end

  def current_account
    return if current_user.blank?

    @current_account ||= if @current_user.is_a? Contact
                           @current_user.account
                         else
                           @current_user.accounts.find(params[:account_id])
                         end
  end
end
