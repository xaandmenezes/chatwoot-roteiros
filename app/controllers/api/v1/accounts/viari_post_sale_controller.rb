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

  def shift
    data = Viari::ShiftService.new(account: Current.account, user: Current.user).fetch_current(
      date: params[:data],
      hour: params[:hora],
      skip_cache: ActiveModel::Type::Boolean.new.cast(params[:refresh])
    )
    render json: { ok: true, data: data }, status: :ok
  end

  def sync_labels
    status, result = @service.fetch_funnel(data_base: params[:data], sync_labels: true)
    render json: result, status: status
  end

  def mark
    status, result = @service.mark_stage(mark_params)
    render json: result, status: status
  end

  def claim
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversationId))
    result = @service.claim_conversation!(conversation)
    render json: { ok: true, data: result }, status: :ok
  end

  def send_message
    conversation = Current.account.conversations.find_by!(display_id: params.require(:conversationId))
    content = params.require(:mensagem).to_s.strip
    return render_empty_message_error if content.blank?

    result = @service.send_manual_message(
      conversation: conversation,
      content: content,
      private_note: params[:notaPrivada],
      stage_attrs: {
        reserva_id: params.require(:reservaId),
        etapa: params.require(:etapa),
        observacoes: params[:observacoes]
      }
    )
    render json: { ok: true, data: result }, status: :ok
  end

  private

  def mark_params
    {
      reserva_id: params.require(:reservaId),
      etapa: params.require(:etapa),
      status: params.require(:status),
      observacoes: params[:observacoes],
      conversation_id: params[:chatwootConversationId].presence&.to_i,
      contact_id: params[:chatwootContactId].presence&.to_i
    }
  end

  def render_empty_message_error
    render json: { ok: false, error: { mensagem: 'Digite uma mensagem antes de enviar.' } },
           status: :unprocessable_entity
  end

  def prepare_viari_post_sale
    head :forbidden and return if Current.user.blank?

    configuration, viari_actor = resolve_viari_credentials
    return render_not_configured if configuration.blank? || viari_actor.blank?

    tenant_id = fetch_viari_tenant_id(configuration, viari_actor)
    return if performed?

    @service = Viari::PostSaleService.new(
      account: Current.account,
      user: Current.user,
      configuration: configuration,
      viari_actor: viari_actor,
      tenant_id: tenant_id
    )
    response.headers['Cache-Control'] = 'no-store'
  end

  def resolve_viari_credentials
    configuration = Viari::Configuration.for(Current.account)
    [configuration, configuration&.actor_for(Current.user)]
  end

  def render_not_configured
    render json: {
      ok: false,
      error: { codigo: 'viari_nao_configurado', mensagem: 'Integração Viari não configurada para este usuário.' }
    }, status: :forbidden
  end

  def fetch_viari_tenant_id(configuration, viari_actor)
    status, cap = Viari::Client.new(configuration, viari_actor).get('capacidades')
    return render(json: cap, status: status) unless status == 200 && cap['ok']

    tenant_id = cap.dig('data', 'tenantId').to_s
    raise Viari::Client::Unavailable unless Viari::Settings::TENANT_ID.match?(tenant_id)

    tenant_id
  end

  def upstream_unavailable
    render json: { ok: false, error: { codigo: 'viari_indisponivel', mensagem: 'Viari indisponível no momento.' } },
           status: :bad_gateway
  end
end
