class Api::V1::Accounts::Conversations::FunnelStagesController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_dashboard_user

  def update
    stage_id = params.key?(:stage_id) ? params[:stage_id] : params.dig(:funnel_stage, :stage_id)
    stage = Psr::ConversationStageService.new(@conversation, actor: Current.user).assign_stage!(
      stage_id: stage_id,
      source: 'manual'
    )

    render json: {
      id: @conversation.display_id,
      psr_funnel_stage_id: @conversation.psr_funnel_stage_id,
      stage: stage ? serialize_stage(stage) : nil
    }
  end

  private

  def ensure_dashboard_user
    return if Current.user.is_a?(User) && Current.account_user.present?

    head :forbidden
  end

  def serialize_stage(stage)
    {
      id: stage.id,
      name: stage.name,
      slug: stage.slug,
      role: stage.role,
      position: stage.position,
      color: stage.color,
      label_titles: stage.label_titles,
      active: stage.active
    }
  end
end
