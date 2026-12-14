class Psr::Ai::ConnectionTester
  TEST_TIMEOUT = 15
  PING_PROMPT = 'Respond with OK.'.freeze

  def initialize(account)
    @account = account
    @settings = Psr::Ai::Settings.new(account)
  end

  def call(input)
    payload = input.to_h.deep_stringify_keys
    provider = build_provider_for_test(payload)
    started_at = Time.current
    result = Psr::Ai::Client.new(account: @account, feature: 'connection_test', providers: [provider]).chat(
      messages: [{ role: 'user', content: PING_PROMPT }],
      timeout: TEST_TIMEOUT
    )

    {
      'ok' => true,
      'latency_ms' => ((Time.current - started_at) * 1000).round,
      'model' => result[:model],
      'provider_type' => provider.provider_type,
      'reasoning_effort' => provider.reasoning_effort.presence
    }.compact
  rescue Psr::Ai::EndpointValidator::InvalidEndpointError, Psr::Ai::Settings::ValidationError, Psr::Ai::Client::Error => e
    { 'ok' => false, 'error' => e.message }
  end

  private

  def build_provider_for_test(payload)
    provider_type = validate_provider_type!(payload['provider_type'])
    base_url = validate_base_url!(payload['base_url'], provider_type)
    model = payload['default_model'].to_s.strip
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.field_required', field: I18n.t('psr_ai.fields.default_model')) if model.blank?

    reasoning_effort = validate_reasoning_effort!(payload['reasoning_effort'])
    api_key = resolve_api_key!(payload, base_url)
    Psr::Ai::ProviderConfig.new(
      id: payload['id'].presence || 'test',
      name: payload['name'].presence || 'Connection test',
      provider_type: provider_type,
      base_url: base_url,
      api_key: api_key,
      model: model,
      reasoning_effort: reasoning_effort,
      enabled: true
    )
  end

  def validate_reasoning_effort!(raw_effort)
    effort = raw_effort.to_s.strip.downcase
    return '' if effort.blank?
    return effort if Psr::Ai::ProviderConfig::REASONING_EFFORTS.include?(effort)

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.unsupported_reasoning_effort', effort: effort)
  end

  def validate_provider_type!(raw_type)
    type = raw_type.to_s.strip
    return type if Psr::Ai::ProviderConfig::PROVIDER_TYPES.include?(type)

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.unsupported_provider_type', type: type)
  end

  def validate_base_url!(raw_url, provider_type)
    candidate = raw_url.to_s.strip.presence || Psr::Ai::ProviderConfig::DEFAULT_BASE_URLS[provider_type]
    Psr::Ai::EndpointValidator.validate!(candidate)
  end

  def resolve_api_key!(payload, new_base_url)
    submitted = payload['api_key'].to_s.strip
    return submitted if submitted.present?

    existing = @settings.find_provider(payload['id'])
    if existing.present? && existing.api_key.present? && Psr::Ai::EndpointValidator.same_origin?(existing.base_url, new_base_url)
      return existing.api_key
    end

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.api_key_required_for_test')
  end
end
