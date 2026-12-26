module AssignmentHandler
  extend ActiveSupport::Concern
  include Events::Types

  included do
    attr_accessor :skip_post_sale_auto_share

    before_save :prepare_shared_access_transition
    before_save :ensure_assignee_is_from_team
    after_save :apply_shared_access_transition
    after_commit :notify_assignment_change, :process_assignment_changes
  end

  private

  def prepare_shared_access_transition
    @shared_access_grant_user_id = nil
    @shared_access_revoke_user_id = nil

    if auto_share_sales_post_sale_handoff?
      @shared_access_grant_user_id = assignee_id_was
    elsif revoke_previous_assignee_shared_access?
      @shared_access_revoke_user_id = assignee_id_was
    end
  end

  def apply_shared_access_transition
    Conversations::SharedAccess.grant!(self, @shared_access_grant_user_id) if @shared_access_grant_user_id.present?
    Conversations::SharedAccess.revoke!(self, @shared_access_revoke_user_id) if @shared_access_revoke_user_id.present?
  ensure
    @shared_access_grant_user_id = nil
    @shared_access_revoke_user_id = nil
  end

  def auto_share_sales_post_sale_handoff?
    return false if skip_post_sale_auto_share || !team_id_changed? || assignee_id_was.blank?

    Conversations::SharedAccess.sales_post_sale_handoff?(self, previous_team_id: team_id_was, new_team: team)
  end

  def revoke_previous_assignee_shared_access?
    return false unless assignee_id_changed? && assignee_id_was.present? && assignee_id_was != assignee_id
    return false if keep_previous_assignee_shared_in_post_sale?

    true
  end

  def keep_previous_assignee_shared_in_post_sale?
    Conversations::SharedAccess.post_sale_team?(account, team) &&
      conversation_participants.exists?(user_id: assignee_id_was, shared_access: true)
  end

  def ensure_assignee_is_from_team
    return unless team_id_changed?
    return if ai_assignee_type.present?
    return if Conversations::AssignmentAccess.enabled?(inbox)

    validate_current_assignee_team
    self.assignee ||= find_assignee_from_team
  end

  def validate_current_assignee_team
    if team_handoff_clears_assignee?
      self.assignee_id = nil
      return
    end

    self.assignee_id = nil if team&.members&.exclude?(assignee)
  end

  def team_handoff_clears_assignee?
    inbox&.restrict_visibility_by_team? && team_id_was.present? && team_id.present? && !assignee_id_changed?
  end

  def find_assignee_from_team
    return if team&.allow_auto_assign.blank?

    team_members_with_capacity = inbox.member_ids_with_assignment_capacity & team.members.ids
    allowed_agent_ids = Psr::NewLeadRoutingPolicy.eligible_agents_for_conversation(
      team_members_with_capacity, self, account_id: account_id
    )
    return if allowed_agent_ids.blank?

    ::AutoAssignment::AgentAssignmentService.new(conversation: self, allowed_agent_ids: allowed_agent_ids).find_assignee
  end

  def notify_assignment_change
    {
      ASSIGNEE_CHANGED => lambda {
        saved_change_to_assignee_id? || saved_change_to_assignee_agent_bot_id? || saved_change_to_ai_assignee_type?
      },
      TEAM_CHANGED => -> { saved_change_to_team_id? }
    }.each do |event, condition|
      condition.call && dispatcher_dispatch(event, previous_changes)
    end
  end

  def process_assignment_changes
    process_assignment_activities
  end

  def process_assignment_activities
    user_name = Current.user.name if Current.user.present?
    create_team_change_activity(user_name) if saved_change_to_team_id?
    return if saved_change_to_team_id? && !Conversations::AssignmentAccess.enabled?(inbox)

    create_assignee_change_activity(user_name) if saved_change_to_assignee_id?
  end

  def self_assign?(assignee_id)
    assignee_id.present? && Current.user&.id == assignee_id
  end
end
