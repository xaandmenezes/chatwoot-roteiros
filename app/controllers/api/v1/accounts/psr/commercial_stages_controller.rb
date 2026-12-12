class Api::V1::Accounts::Psr::CommercialStagesController < Api::V1::Accounts::BaseController
  before_action :ensure_dashboard_user
  before_action :fetch_funnel_stage, only: [:update, :destroy]

  def index
    Psr::CommercialSetupService.ensure_for_account!(Current.account)
    stages = Current.account.psr_funnel_stages.ordered
    render json: { payload: stages.map { |stage| serialize_stage(stage) } }
  end

  def create
    attrs = funnel_stage_params.to_h
    attrs['position'] = next_position if attrs['position'].blank?
    stage = Current.account.psr_funnel_stages.create!(attrs)
    render json: { payload: serialize_stage(stage) }, status: :created
  end

  def update
    @funnel_stage.update!(funnel_stage_params)
    render json: { payload: serialize_stage(@funnel_stage) }
  end

  def destroy
    @funnel_stage.destroy!
    head :ok
  end

  def reorder
    ids = parse_ordered_ids
    return render_could_not_create_error('Invalid ordered_ids') unless valid_ordered_ids?(ids)

    reorder_stages!(ids)
    stages = Current.account.psr_funnel_stages.ordered
    render json: { payload: stages.map { |stage| serialize_stage(stage) } }
  end

  private

  def ensure_dashboard_user
    return if Current.user.is_a?(User) && Current.account_user.present?

    head :forbidden
  end

  def fetch_funnel_stage
    @funnel_stage = Current.account.psr_funnel_stages.find(params[:id])
  end

  def funnel_stage_params
    raw_params = params[:funnel_stage].present? ? params.require(:funnel_stage) : params.require(:stage)
    raw_params.permit(:name, :slug, :role, :position, :color, :active, label_titles: [])
  end

  def next_position
    (Current.account.psr_funnel_stages.maximum(:position) || -1) + 1
  end

  def parse_ordered_ids
    raw_ids = params[:ordered_ids]
    return nil unless raw_ids.is_a?(Array) && raw_ids.any?

    raw_ids.map do |id|
      return nil unless id.is_a?(Integer) || id.to_s.match?(/\A\d+\z/)

      id.to_i
    end
  end

  def valid_ordered_ids?(ids)
    return false if ids.blank? || ids.uniq.length != ids.length

    account_stage_ids = Current.account.psr_funnel_stages.pluck(:id)
    ids.sort == account_stage_ids.sort
  end

  def reorder_stages!(ids)
    stages_by_id = Current.account.psr_funnel_stages.index_by(&:id)
    Psr::FunnelStage.transaction do
      ids.each_with_index do |stage_id, index|
        stages_by_id.fetch(stage_id).update!(position: index)
      end
    end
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
