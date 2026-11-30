class Api::V1::Accounts::Psr::LabelMappingsController < Api::V1::Accounts::BaseController
  before_action :check_admin_authorization?
  before_action :fetch_label_mapping, only: [:update, :destroy]

  def index
    mapping_type = params[:mapping_type].presence
    return render_could_not_create_error('Invalid mapping_type') if mapping_type && Psr::LabelMapping::MAPPING_TYPES.exclude?(mapping_type)

    mappings = Current.account.psr_label_mappings
    mappings = mappings.by_type(mapping_type) if mapping_type
    mappings = mappings.order(mapping_type: :asc, priority: :asc, label_title: :asc, id: :asc)
    render json: { payload: mappings.map { |mapping| serialize_mapping(mapping) } }
  end

  def create
    mapping = Current.account.psr_label_mappings.create!(label_mapping_params)
    render json: { payload: serialize_mapping(mapping) }, status: :created
  end

  def update
    @label_mapping.update!(label_mapping_params)
    render json: { payload: serialize_mapping(@label_mapping) }
  end

  def destroy
    @label_mapping.destroy!
    head :ok
  end

  private

  def fetch_label_mapping
    @label_mapping = Current.account.psr_label_mappings.find(params[:id])
  end

  def label_mapping_params
    params.require(:label_mapping).permit(
      :label_title,
      :mapping_type,
      :canonical_value,
      :origin_channel,
      :utm_source,
      :utm_medium,
      :priority,
      :active
    )
  end

  def serialize_mapping(mapping)
    {
      id: mapping.id,
      label_title: mapping.label_title,
      mapping_type: mapping.mapping_type,
      canonical_value: mapping.canonical_value,
      origin_channel: mapping.origin_channel,
      utm_source: mapping.utm_source,
      utm_medium: mapping.utm_medium,
      priority: mapping.priority,
      active: mapping.active
    }
  end
end
