class Api::V1::Accounts::Conversations::TourInterestsController < Api::V1::Accounts::Conversations::BaseController
  before_action :ensure_dashboard_user
  before_action :reject_group_conversation

  def show
    render json: serialized_state
  end

  def update
    tags = Array(params[:tags]).map(&:to_s)
    result = Psr::Interests::TagApplier.new(@conversation).apply(tags, replace: true, source: 'manual')
    render json: serialized_state.merge(applied: result[:applied])
  end

  def import_viari
    result = Psr::Interests::CatalogService.import_from_viari!(account: Current.account, user: Current.user)
    render json: serialized_state.merge(imported_count: result[:imported_count])
  rescue Viari::Client::Unavailable => e
    render json: { error: 'viari_unavailable', message: e.message }, status: :bad_gateway
  end

  def sync_viari
    tags = params.key?(:tags) ? Array(params[:tags]).map(&:to_s) : nil
    result = Psr::Interests::ViariSyncService.new(conversation: @conversation, user: Current.user).sync(tags: tags)
    status = result[:synced] ? :ok : :unprocessable_entity
    render json: result.merge(state: serialized_state), status: status
  end

  private

  def ensure_dashboard_user
    head :forbidden unless dashboard_user?
  end

  def reject_group_conversation
    return unless Psr::MessageEligibility.group_conversation?(@conversation)

    render json: { error: 'group_not_supported' }, status: :unprocessable_entity
  end

  def serialized_state
    catalog = Psr::Interests::CatalogService.list(Current.account)
    applier = Psr::Interests::TagApplier.new(@conversation)
    config = Viari::Configuration.for(Current.account)

    {
      tags: applier.current_interest_tags(catalog),
      catalog: catalog,
      viari_configured: config.enabled?,
      viari_linked: viari_linked?(config)
    }
  end

  def viari_linked?(config)
    return false unless config.enabled? && @conversation.contact_id.present?

    ViariContactLink.exists?(
      account_id: Current.account.id,
      contact_id: @conversation.contact_id,
      tenant_id: config.namespace,
      status: 'confirmed'
    )
  end
end
