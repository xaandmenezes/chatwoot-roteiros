class Psr::Copilot::ViariContextService
  CACHE_PREFIX = 'PSR_COPILOT_VIARI_CONTEXT'.freeze
  SCOPE_CACHE_PREFIX = 'PSR_COPILOT_VIARI_SCOPE'.freeze
  CACHE_TTL = 90
  SCOPE_CACHE_TTL = 900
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

    cached = read_cache
    return cached if cached

    result = fetch_uncached_context(configuration)
    write_cache(result) if result
    result || empty_result
  rescue StandardError => e
    Rails.logger.warn("[PSR::Copilot] Read-only Viari context unavailable for conversation #{@conversation.id}: #{e.class} - #{e.message}")
    empty_result
  end

  def linked_hint?
    resolved_configuration.present?
  end

  def cache_key
    "#{CACHE_PREFIX}:acct:#{@account.id}:conv:#{@conversation.id}:user:#{@user.id}"
  end

  private

  def resolved_configuration
    return unless @contact && @user.is_a?(User)
    return if Psr::MessageEligibility.group_conversation?(@conversation)

    configuration = Viari::Configuration.for(@account)
    return if configuration&.actor_for(@user).blank?
    return unless contact_linked?(configuration)

    configuration
  end

  def contact_linked?(configuration)
    scope = resolved_integration_scope(configuration)
    relation = Viari::ContactLink.where(contact_id: @contact.id).where.not(customer_id: nil)
    relation = relation.where(integration_scope: scope) if scope.present?
    relation.exists?
  end

  def resolved_integration_scope(configuration)
    return configuration.integration_scope if configuration.respond_to?(:integration_scope) && configuration.integration_scope.present?

    cached_scope = read_scope_cache(configuration)
    return cached_scope if cached_scope.present?
    return unless configuration.respond_to?(:tenant_id) && configuration.tenant_id.present?

    configuration.binding_scope(configuration.tenant_id)
  end

  def fetch_uncached_context(configuration)
    client = Viari::Client.new(configuration, configuration.actor_for(@user))
    tenant_id = fetch_tenant_id(client)
    return if tenant_id.blank?

    scope = configuration.binding_scope(tenant_id)
    write_scope_cache(configuration, scope)
    customer_id = Viari::ContactBinding.new(@contact, scope).customer_id
    return empty_result if customer_id.blank?

    fetch_summary(client, customer_id)
  end

  def fetch_tenant_id(client)
    _status, response = client.get('capacidades')
    return unless response.is_a?(Hash) && response['ok']

    tenant_id = response.dig('data', 'tenantId').to_s
    tenant_id if Viari::Settings::TENANT_ID.match?(tenant_id)
  end

  def fetch_summary(client, customer_id)
    query = { 'clienteId' => customer_id }
    _status, response = client.get('resumo_comercial', query)
    return unless response.is_a?(Hash) && response['ok'] && response['data'].is_a?(Hash)

    summary_text = format_summary(response['data'])
    { linked: true, text: summary_text }
  end

  def read_cache
    raw = Redis::Alfred.get(cache_key)
    return if raw.blank?

    parsed = JSON.parse(raw)
    return unless parsed.is_a?(Hash) && parsed.key?('linked')

    { linked: parsed['linked'] == true, text: parsed['text'] }
  rescue JSON::ParserError, Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed reading Viari context cache for #{cache_key}: #{e.class}")
    nil
  end

  def write_cache(result)
    Redis::Alfred.set(cache_key, result.to_json, ex: CACHE_TTL)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError => e
    Rails.logger.warn("[PSR::Copilot] Failed writing Viari context cache for #{cache_key}: #{e.class}")
  end

  def scope_cache_key(configuration)
    origin_digest = OpenSSL::Digest::SHA256.hexdigest(configuration.origin.normalize.to_s)[0, 16]
    "#{SCOPE_CACHE_PREFIX}:acct:#{@account.id}:origin:#{origin_digest}"
  end

  def read_scope_cache(configuration)
    Redis::Alfred.get(scope_cache_key(configuration)).presence
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
  end

  def write_scope_cache(configuration, scope)
    Redis::Alfred.set(scope_cache_key(configuration), scope, ex: SCOPE_CACHE_TTL)
  rescue Redis::BaseError, RedisClient::Error, ConnectionPool::TimeoutError
    nil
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
