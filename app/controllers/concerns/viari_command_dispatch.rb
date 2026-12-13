module ViariCommandDispatch
  private

  def handle_read_side_effects(action, result)
    return unless result['ok']

    if action == 'resumo_comercial'
      event_sync.sync_from_summary(result.dig('data', 'negociacoes'))
      result['data'] = result['data'].merge('auditEvents' => Viari::CommercialEventSync.audit_for(@conversation))
    elsif action == 'cliente_detalhe'
      sync_viari_travel_dates(action, result['data'])
    end
  end

  def execute_command(action)
    data = command_payload(action)
    key = claim_command_key(action, data)
    status, result = @client.post(action, command_attributes.merge(dados: data), key)
    handle_command_result(action, data, key, status, result)
    relay([status, result])
  end

  def command_payload(action)
    data = params.fetch(:dados, ActionController::Parameters.new).permit(*Viari::CommandContracts::COMMANDS.fetch(action)).to_h
    apply_phone_privacy!(action, data) if restricted_phone?
    data['cancelamentoParcial']['chaveOperacao'] = idempotency_key if action == 'reserva_editar' && data['cancelamentoParcial'].is_a?(Hash)
    data
  end

  def apply_phone_privacy!(action, data)
    return data.delete('telefone') if action == 'cliente_editar'
    return unless action == 'cliente_criar'

    phone = @conversation.contact&.phone_number.to_s.strip
    phone.present? ? data['telefone'] = phone : data.delete('telefone')
  end

  def claim_command_key(action, data)
    return idempotency_key unless action == 'cliente_criar'

    @binding.claim_creation(data.merge('chatwoot_actor' => Current.user.id, 'viari_actor' => @viari_actor), idempotency_key)
  end

  def command_attributes
    attributes = params.permit(:orcamentoId, :reservaId, :grupoId, :revisao).to_h
    attributes[:clienteId] = @binding.customer_id if @binding.customer_id
    attributes
  end

  def handle_command_result(action, data, key, status, result)
    @binding.release_creation(key) if action == 'cliente_criar' && [400, 403, 422].include?(status)
    return unless result['ok']

    @binding.bind(result.fetch('data').fetch('id'), creation_key: key) if action == 'cliente_criar'
    event_sync.sync_command(action, result['data']) if result['data'].is_a?(Hash)
    sync_command_travel_dates(action, data, result['data'])
  end

  def sync_command_travel_dates(action, data, result_data)
    return unless Viari::CommandContracts::DATE_SYNC_COMMANDS.include?(action)

    payload = (data.is_a?(Hash) ? data : {}).merge(result_data.is_a?(Hash) ? result_data : {})
    sync_viari_travel_dates(action, payload)
  end

  def sync_viari_travel_dates(action, payload)
    Psr::TravelDates::ViariSync.sync_from_payload(contact: @conversation.contact, payload: payload)
  rescue StandardError => e
    Rails.logger.warn("[PSR::TravelDates] Viari sync failed (#{action}) for conversation #{@conversation.id}: #{e.class} - #{e.message}")
  end
end
