class Psr::Ai::SettingsPayloadNormalizer
  MAX_PROVIDERS = 20
  MAX_NAME_LENGTH = 80
  MAX_MODEL_LENGTH = 150
  UUID_PATTERN = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  def initialize(encryptor:, existing_providers:, features:, existing_automation: {})
    @encryptor = encryptor
    @existing_by_id = existing_providers.index_by(&:id)
    @features = features
    @existing_automation = existing_automation.is_a?(Hash) ? existing_automation.deep_stringify_keys : {}
  end

  def normalize(input)
    payload = input.to_h.deep_stringify_keys
    providers = normalize_providers(payload['providers'])
    routing = normalize_routing(payload['routing'], providers)
    result = { 'providers' => providers, 'routing' => routing }
    automation = normalize_automation(payload['automation'])
    result['automation'] = automation if automation.present?
    result
  end

  private

  def normalize_providers(entries)
    list = Array(entries)
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.too_many_providers', max: MAX_PROVIDERS) if list.size > MAX_PROVIDERS

    seen_ids = {}
    list.map { |entry| normalize_provider(entry, seen_ids) }
  end

  def normalize_provider(entry, seen_ids)
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.invalid_provider_payload') unless entry.is_a?(Hash)

    id = resolve_provider_id(entry['id'], seen_ids)
    provider_type = validate_provider_type!(entry['provider_type'])
    base_url = validate_base_url!(entry['base_url'], provider_type)
    api_key = resolve_api_key!(entry['api_key'], @existing_by_id[id], base_url)

    build_persisted_provider(id: id, entry: entry, provider_type: provider_type, base_url: base_url, api_key: api_key)
  end

  def build_persisted_provider(id:, entry:, provider_type:, base_url:, api_key:)
    {
      'id' => id,
      'name' => validate_text!(entry['name'], field_key: :name, max: MAX_NAME_LENGTH),
      'provider_type' => provider_type,
      'base_url' => base_url,
      'default_model' => validate_text!(entry['default_model'], field_key: :default_model, max: MAX_MODEL_LENGTH),
      'reasoning_effort' => validate_optional_reasoning_effort!(entry['reasoning_effort']),
      'enabled' => ActiveModel::Type::Boolean.new.cast(entry.fetch('enabled', true)) == true,
      'encrypted_api_key' => @encryptor.encrypt(api_key, id)
    }
  end

  def resolve_provider_id(raw_id, seen_ids)
    id = raw_id.to_s.strip.presence || SecureRandom.uuid
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.invalid_provider_id') unless UUID_PATTERN.match?(id)
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.duplicate_provider_id') if seen_ids[id]

    seen_ids[id] = true
    id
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

  def resolve_api_key!(raw_key, existing, new_base_url)
    submitted = raw_key.to_s.strip
    return submitted if submitted.present?
    return existing.api_key if reusable_existing_key?(existing, new_base_url)

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.api_key_required')
  end

  def reusable_existing_key?(existing, new_base_url)
    existing.present? &&
      existing.api_key.present? &&
      Psr::Ai::EndpointValidator.same_origin?(existing.base_url, new_base_url)
  end

  def validate_text!(value, field_key:, max:)
    text = value.to_s.strip
    field = I18n.t("psr_ai.fields.#{field_key}")
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.field_required', field: field) if text.blank?
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.field_too_long', field: field) if text.length > max

    text
  end

  def normalize_routing(raw, persisted_providers)
    valid_ids = persisted_providers.index_by { |item| item['id'] }
    routing_hash = raw.is_a?(Hash) ? raw : {}

    @features.index_with do |feature|
      normalize_feature_route(routing_hash[feature], valid_ids)
    end
  end

  def normalize_feature_route(route, valid_ids)
    data = route.is_a?(Hash) ? route : {}
    primary_id = normalize_route_provider_id(data['provider_id'], valid_ids)
    return empty_route if primary_id.blank?

    fallback_id = normalize_route_provider_id(data['fallback_provider_id'], valid_ids)
    normalized = {
      'provider_id' => primary_id,
      'model' => validate_optional_model!(data['model']),
      'reasoning_effort' => validate_optional_reasoning_effort!(data['reasoning_effort']),
      'fallback_provider_id' => fallback_id,
      'fallback_model' => fallback_id.present? ? validate_optional_model!(data['fallback_model']) : '',
      'fallback_reasoning_effort' => fallback_id.present? ? validate_optional_reasoning_effort!(data['fallback_reasoning_effort']) : ''
    }
    validate_distinct_fallback!(normalized, valid_ids)
    normalized
  end

  def validate_distinct_fallback!(route, valid_ids)
    primary_id = route['provider_id']
    return if route['fallback_provider_id'] != primary_id

    default_model = valid_ids.dig(primary_id, 'default_model').to_s
    effective_primary = route['model'].presence || default_model
    effective_fallback = route['fallback_model'].presence || default_model
    return if effective_fallback != effective_primary

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.fallback_same_as_primary')
  end

  def empty_route
    {
      'provider_id' => '',
      'model' => '',
      'reasoning_effort' => '',
      'fallback_provider_id' => '',
      'fallback_model' => '',
      'fallback_reasoning_effort' => ''
    }
  end

  def normalize_route_provider_id(raw_id, valid_ids)
    provider_id = raw_id.to_s.strip
    return '' if provider_id.blank?
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.referenced_provider_not_found') unless valid_ids.key?(provider_id)

    provider_id
  end

  def validate_optional_model!(value)
    model = value.to_s.strip
    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.model_name_too_long') if model.length > MAX_MODEL_LENGTH

    model
  end

  def validate_optional_reasoning_effort!(value)
    effort = value.to_s.strip.downcase
    return '' if effort.blank?
    return effort if Psr::Ai::ProviderConfig::REASONING_EFFORTS.include?(effort)

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.unsupported_reasoning_effort', effort: effort)
  end

  def normalize_automation(raw)
    automation = @existing_automation.dup
    return automation unless raw.is_a?(Hash)

    cast_boolean_automation!(automation, raw, 'auto_travel_dates_enabled')
    cast_boolean_automation!(automation, raw, 'auto_recap_enabled')
    assign_recap_daily_limit!(automation, raw)
    automation
  end

  def assign_recap_daily_limit!(automation, raw)
    return unless raw.key?('recap_daily_account_limit')

    automation['recap_daily_account_limit'] = validate_recap_daily_limit!(raw['recap_daily_account_limit'])
  end

  def cast_boolean_automation!(automation, raw, key)
    return unless raw.key?(key)

    automation[key] = ActiveModel::Type::Boolean.new.cast(raw[key]) == true
  end

  def validate_recap_daily_limit!(raw_value)
    parsed = parse_strict_integer(raw_value)
    min = Psr::Ai::Settings::MIN_RECAP_DAILY_ACCOUNT_LIMIT
    max = Psr::Ai::Settings::MAX_RECAP_DAILY_ACCOUNT_LIMIT
    return parsed if parsed&.between?(min, max)

    raise Psr::Ai::Settings::ValidationError, I18n.t('psr_ai.errors.invalid_recap_daily_account_limit', min: min, max: max)
  end

  def parse_strict_integer(value)
    return value if value.is_a?(Integer)
    return unless value.is_a?(String)

    trimmed = value.strip
    return unless /\A-?\d+\z/.match?(trimmed)

    Integer(trimmed, 10, exception: false)
  end
end
