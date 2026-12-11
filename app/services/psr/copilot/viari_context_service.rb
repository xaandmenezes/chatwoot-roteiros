class Psr::Copilot::ViariContextService
  MAX_ITEMS = 5
  MAX_SUMMARY_CHARS = 1_800

  def initialize(conversation:, user:)
    @conversation = conversation
    @account = conversation.account
    @contact = conversation.contact
    @user = user
  end

  def call
    configuration = resolved_configuration
    return empty_result unless configuration

    client = Viari::Client.new(configuration, configuration.actor_for(@user))
    customer_id = resolve_bound_customer_id(client, configuration)
    return empty_result if customer_id.blank?

    fetch_summary(client, customer_id)
  rescue StandardError => e
    Rails.logger.warn("[PSR::Copilot] Read-only Viari context unavailable for conversation #{@conversation.id}: #{e.class} - #{e.message}")
    empty_result
  end

  def linked_hint?
    resolved_configuration.present?
  end

  private

  def resolved_configuration
    return unless @contact && @user.is_a?(User)
    return if Ryze::GroupConversations.group?(@conversation)

    configuration = Viari::Configuration.for(@account)
    return if configuration&.actor_for(@user).blank?
    return unless Viari::ContactLink.exists?(contact_id: @contact.id)

    configuration
  end

  def resolve_bound_customer_id(client, configuration)
    _status, response = client.get('capacidades')
    return unless response.is_a?(Hash) && response['ok']

    tenant_id = response.dig('data', 'tenantId').to_s
    return unless Viari::Settings::TENANT_ID.match?(tenant_id)

    Viari::ContactBinding.new(@contact, configuration.binding_scope(tenant_id)).customer_id
  end

  def fetch_summary(client, customer_id)
    query = { 'clienteId' => customer_id }
    _status, response = client.get('resumo_comercial', query)
    return empty_result unless response.is_a?(Hash) && response['ok'] && response['data'].is_a?(Hash)

    summary_text = format_summary(response['data'])
    { linked: true, text: summary_text }
  end

  def format_summary(data)
    lines = []
    append_customer_lines(lines, data['cliente'])
    append_negotiation_lines(lines, extract_negotiations(data))
    lines.join("\n").truncate(MAX_SUMMARY_CHARS).presence
  end

  def append_customer_lines(lines, customer)
    return unless customer.is_a?(Hash)

    fields = [
      customer['nome'].present? ? "Cliente Viari: #{customer['nome']}" : nil,
      customer['hotelHospedado'].present? ? "Hotel: #{customer['hotelHospedado']}" : nil,
      customer['dataChegada'].present? ? "Chegada Viari: #{customer['dataChegada']}" : nil,
      customer['dataPartida'].present? ? "Partida Viari: #{customer['dataPartida']}" : nil
    ].compact
    lines << fields.join(' | ') if fields.any?
  end

  def extract_negotiations(data)
    Array(data['negociacoes']).presence ||
      (Array(data['orcamentos']) + Array(data['reservas']))
  end

  def append_negotiation_lines(lines, items)
    items.select { |item| item.is_a?(Hash) }.first(MAX_ITEMS).each do |item|
      parts = [
        item['tipo'] || item['categoria'],
        item['codigo'] || item['numero'],
        item['status'],
        format_period(item),
        format_value(item)
      ].compact
      lines << "- #{parts.join(' | ')}" if parts.any?
    end
  end

  def format_period(item)
    start_val = item['periodoInicio'] || item['dataChegada'] || item['data']
    end_val = item['periodoFim'] || item['dataPartida']
    return if start_val.blank? && end_val.blank?

    end_val.present? ? "#{start_val} a #{end_val}" : start_val.to_s
  end

  def format_value(item)
    amount = item['valorTotal'] || item['valor']
    "Valor: #{amount}" if amount.present?
  end

  def empty_result
    { linked: false, text: nil }
  end
end
