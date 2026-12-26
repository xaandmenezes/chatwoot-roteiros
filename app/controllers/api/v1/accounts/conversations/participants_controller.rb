class Api::V1::Accounts::Conversations::ParticipantsController < Api::V1::Accounts::Conversations::BaseController
  include Events::Types

  before_action :validate_participant_ids, only: [:create, :update]

  def show
    @participants = Conversations::SharedAccess.visible_participants(@conversation)
  end

  def create
    participant_ids_to_add = participants_to_be_added_ids

    ActiveRecord::Base.transaction do
      @participants = participant_ids_to_add.filter_map { |user_id| Conversations::SharedAccess.grant!(@conversation, user_id) }
    end
    notify_participant_changes(added_ids: participant_ids_to_add, removed_ids: [])
  end

  def update
    participant_ids_to_add = participants_to_be_added_ids
    participant_ids_to_remove = participants_to_be_removed_ids

    ActiveRecord::Base.transaction do
      participant_ids_to_add.each { |user_id| Conversations::SharedAccess.grant!(@conversation, user_id) }
      participant_ids_to_remove.each { |user_id| @conversation.conversation_participants.find_by(user_id: user_id)&.destroy }
    end
    notify_participant_changes(added_ids: participant_ids_to_add, removed_ids: participant_ids_to_remove)
    @participants = Conversations::SharedAccess.visible_participants(@conversation).reload
    render action: 'show'
  end

  def destroy
    participant_ids_to_remove = @conversation.conversation_participants.where(user_id: params[:user_ids]).pluck(:user_id)

    ActiveRecord::Base.transaction do
      params[:user_ids].map { |user_id| @conversation.conversation_participants.find_by(user_id: user_id)&.destroy }
    end
    notify_participant_changes(added_ids: [], removed_ids: participant_ids_to_remove)
    head :ok
  end

  private

  def participants_to_be_added_ids
    participant_ids - current_participant_ids
  end

  def participants_to_be_removed_ids
    current_participant_ids - participant_ids
  end

  def current_participant_ids
    @current_participant_ids ||= Conversations::SharedAccess.visible_participants(@conversation).pluck(:user_id)
  end

  def participant_ids
    @participant_ids ||= params[:user_ids].map(&:to_i)
  end

  def validate_participant_ids
    invalid_ids = participants_to_be_added_ids - @conversation.inbox.assignable_agents.map(&:id)
    return if invalid_ids.empty?

    render json: { error: 'Invalid participant IDs' }, status: :unprocessable_entity
  end

  def notify_participant_changes(added_ids:, removed_ids:)
    return if added_ids.empty? && removed_ids.empty?

    notify_unread_count_change
    Conversations::SharedAccess.notify_revoked_users(@conversation, removed_ids)
    Conversations::SharedAccess.broadcast_conversation_updated(@conversation)
  end

  def notify_unread_count_change
    return unless Current.account.feature_enabled?('conversation_unread_counts')
    return unless Current.account.feature_enabled?('unread_count_for_filters') ||
                  Ryze::GroupConversations.enabled_inbox?(@conversation.inbox) ||
                  Conversations::SharedAccess.restricted_inbox?(@conversation.inbox)

    Rails.configuration.dispatcher.dispatch(CONVERSATION_UNREAD_COUNT_CHANGED, Time.zone.now, conversation: @conversation)
  end
end
