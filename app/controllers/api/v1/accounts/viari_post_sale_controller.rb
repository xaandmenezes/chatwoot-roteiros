class Api::V1::Accounts::ViariPostSaleController < Api::V1::Accounts::BaseController
  before_action :prepare_viari_post_sale
  rescue_from Viari::Client::Unavailable, with: :upstream_unavailable

  def show
    status, result = @service.fetch_funnel(
      data_base: params[:data],
      sync_labels: ActiveModel::Type::Boolean.new.cast(params[:sync_labels])
    )
    render json: result, status: status
  end

  def sync_labels
    status, result = @service.fetch_funnel(data_base: params[:data], sync_labels: true)
    render json: result, status: status
  end

  def mark
    status, result = @service.mark_stage(
      reserva_id: params.require(:reservaId),
      etapa: params.require(:etapa),
      status: params.require(:status),
      observacoes: params[:observacoes],
      conversation_id: params[:chatwootConversationId].presence&.to_i,
      contact_id: params[:chatwootContactId].presence&.to_i
    )
    render json: result, status: status
  end

  def send_message
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversationId))
    content = params.require(:mensagem).to_s.strip
    return render json: { ok: false, error: { mensagem: 'Digite uma mensagem antes de enviar.' } }, status: :unprocessable_entity if content.blank?

    result = @service.send_manual_message(
      conversation: conversation,
      content: content,
      private_note: params[:notaPrivada],
      reserva_id: params.require(:reservaId),
      etapa: params.require(:etapa),
      observacoes: params[:observacoes]
    )
    render json: { ok: true, data: result }, status: :ok
  end

  private

  def prepare_viari_post_sale
    head :forbidden and return unless Current.user.present?

    configuration = Viari::Configuration.for(Current.account)
    viari_actor = configuration&.actor_for(Current.user)
    if configuration.blank? || viari_actor.blank?
      render json: {
        ok: false,
        error: { codigo: 'viari_nao_configurado', mensagem: 'Integração Viari não configurada para este usuário.' }
      }, status: :forbidden and return
    end

    client = Viari::Client.new(configuration, viari_actor)
    status, cap = client.get('capacidades')
    unless status == 200 && cap['ok']
      render json: cap, status: status and return
    end

    tenant_id = cap.dig('data', 'tenantId').to_s
    raise Viari::Client::Unavailable unless Viari::Settings::TENANT_ID.match?(tenant_id)

    @service = Viari::PostSaleService.new(
      account: Current.account,
      user: Current.user,
      configuration: configuration,
      viari_actor: viari_actor,
      tenant_id: tenant_id
    )
    response.headers['Cache-Control'] = 'no-store'
  end

  def upstream_unavailable
    render json: { ok: false, error: { codigo: 'viari_indisponivel', mensagem: 'Viari indisponível no momento.' } }, status: :bad_gateway
  end
end
