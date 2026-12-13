class Api::V1::Accounts::Conversations::ViariController < Api::V1::Accounts::Conversations::BaseController
  include Viari::CommandContracts
  include ViariCommandDispatch

  before_action :prepare_integration
  rescue_from Viari::Client::Unavailable, with: :upstream_unavailable

  rescue_from Viari::ContactBinding::Conflict do
    head :conflict
  end

  def show
    action = params[:acao]
    return handle_special_read(action) if SPECIAL_READS.include?(action)
    return head :bad_request unless READS.key?(action)
    return head :conflict unless read_allowed?(action)

    status, result = @client.get(action, read_params(action))
    handle_read_side_effects(action, result)
    relay([status, result])
  end

  def create
    action = params.require(:acao)
    return head :bad_request unless Viari::Settings::UUID.match?(idempotency_key)
    return dispatch_special_command(action) if %w[cliente_vincular abrir_nativo].include?(action)
    return head :bad_request unless COMMANDS.key?(action)
    return head :conflict unless command_allowed?(action)
    return render json: { ok: true, data: { id: @binding.customer_id } } if already_bound_create?(action)

    execute_command(action)
  end

  private

  def prepare_integration
    head :forbidden and return unless integration_allowed?

    @client = Viari::Client.new(@configuration, @viari_actor)
    status, response_data = @client.get('capacidades')
    return relay([status, response_data]) unless response_data['ok']

    bind_tenant_context(response_data.fetch('data'))
  end

  def integration_allowed?
    return false unless dashboard_user?

    @configuration = Viari::Configuration.for(Current.account)
    @viari_actor = @configuration&.actor_for(Current.user)
    @viari_actor.present? && !Ryze::GroupConversations.group?(@conversation)
  end

  def bind_tenant_context(capabilities)
    @capabilities = capabilities
    tenant_id = @capabilities['tenantId']
    raise Viari::Client::Unavailable unless Viari::Settings::TENANT_ID.match?(tenant_id.to_s)

    @binding = Viari::ContactBinding.new(@conversation.contact, @configuration.binding_scope(tenant_id))
    response.headers['Cache-Control'] = 'no-store'
  end

  def handle_special_read(action)
    return render_context if action == 'contexto'
    return render json: { ok: true, data: @capabilities.slice('acoes') } if action == 'capacidades'

    search_customer
  end

  def dispatch_special_command(action)
    action == 'cliente_vincular' ? link_customer : launch_native
  end

  def read_allowed?(action)
    @binding.customer_id.present? || UNBOUND_READS.include?(action)
  end

  def read_params(action)
    allowed = READS.fetch(action)
    permitted = allowed.empty? ? {} : params.permit(*allowed).to_h
    permitted.merge('clienteId' => @binding.customer_id)
  end

  def command_allowed?(action)
    UNBOUND_COMMANDS.include?(action) || @binding.customer_id.present?
  end

  def already_bound_create?(action)
    action == 'cliente_criar' && @binding.customer_id.present?
  end

  def idempotency_key
    request.headers['Idempotency-Key'].to_s
  end

  def search_customer
    phone = @conversation.contact.phone_number
    return render json: { ok: true, data: { clientes: [] } } if phone.blank?

    status, result = @client.get('cliente_buscar', telefone: phone)
    candidates = customer_candidates(status, result)
    return relay([status, result]) unless candidates.is_a?(Array)

    fields = restricted_phone? ? %w[id nome hotelHospedado dataChegada dataPartida] : %w[id nome telefone hotelHospedado dataChegada dataPartida]
    render json: { ok: true, data: { clientes: candidates.map { |c| c.slice(*fields) } } }
  end

  def customer_candidates(status, result)
    return [result.dig('data', 'cliente')].compact if result['ok']
    return result.dig('error', 'detalhes', 'candidatos') if status == 409

    nil
  end

  def link_customer
    id = params.require(:clienteId)
    recently_created = ActiveModel::Type::Boolean.new.cast(params[:recemCriado])
    phone = @conversation.contact.phone_number
    return head :unprocessable_entity if phone.blank? && !recently_created

    payload = recently_created ? { recemCriado: true } : { telefone: phone }
    payload[:telefone] = phone if phone.present?
    status, result = @client.post('cliente_vincular', { clienteId: id, dados: payload }, idempotency_key)
    return relay([status, result]) unless result['ok']

    @binding.bind(id)
    render json: { ok: true, data: { clienteId: id } }
  end

  def launch_native
    return head :forbidden unless native_launch_allowed?

    data = native_launch_data
    return head :conflict if @binding.customer_id.blank? && data['destino'] != 'cliente_criar'

    status, result = @client.post('abrir_nativo', native_launch_attributes.merge(dados: data), idempotency_key)
    return relay([status, result]) unless result['ok']

    launch = Viari::NativeLaunch.new(@configuration.origin, result.fetch('data')).data
    render json: { ok: true, data: launch }, status: status
  end

  def native_launch_data
    data = params.fetch(:dados, ActionController::Parameters.new).permit(:destino, :orcamentoId, :reservaId, :grupoId).to_h
    if data['destino'] == 'cliente_criar'
      prefill = contact_prefill
      data['prefill'] = prefill if prefill.present?
    end
    data['ocultarTelefone'] = true if restricted_phone?
    data
  end

  def native_launch_attributes
    attributes = params.permit(:orcamentoId, :reservaId, :grupoId).to_h
    attributes[:clienteId] = @binding.customer_id if @binding.customer_id
    attributes
  end

  def render_context
    acoes = Array(@capabilities['acoes'])
    acoes -= ['abrir_nativo'] unless native_launch_allowed?
    render json: {
      ok: true,
      data: {
        clienteId: @binding.customer_id, accountId: Current.account.id,
        userId: Current.user.id, agentName: Current.user.name,
        viariActorId: @viari_actor, viariActor: @capabilities['ator'],
        acoes: acoes, hideContactPhone: restricted_phone?,
        canOpenNative: native_launch_allowed?,
        auditEvents: Viari::CommercialEventSync.audit_for(@conversation)
      }
    }
  end

  def contact_prefill
    contact = @conversation.contact
    {
      'nome' => contact.name.to_s.strip.presence,
      'telefone' => contact.phone_number.to_s.strip.presence,
      'email' => contact.email.to_s.strip.presence
    }.merge(Psr::TravelDates::ViariSync.prefill_dates(contact)).compact
  end

  def restricted_phone?
    !Contacts::PiiVisibility.current_user_can_view_phone? ||
      @capabilities&.dig('permissoes', 'verTelefoneCliente') == false
  end

  def native_launch_allowed?
    return false if @capabilities&.dig('permissoes', 'abrirNativo') == false
    return true unless restricted_phone?

    @capabilities&.dig('permissoes', 'suportaOcultarTelefoneNativo') == true
  end

  def event_sync
    @event_sync ||= Viari::CommercialEventSync.new(@conversation, user: Current.user, viari_actor: @viari_actor)
  end

  def relay(result)
    status, body = result
    body = Contacts::PiiRedactor.redact_viari_payload(body, contact_phone: @conversation.contact&.phone_number) if restricted_phone?
    render json: body, status: status
  end

  def upstream_unavailable
    render json: { ok: false, error: { codigo: 'viari_unavailable' } }, status: :bad_gateway
  end
end
