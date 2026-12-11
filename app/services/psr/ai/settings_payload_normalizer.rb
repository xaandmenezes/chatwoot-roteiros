class Psr::Ai::SettingsPayloadNormalizer
  MAX_PROVIDERS = 20
  MAX_NAME_LENGTH = 80
  MAX_MODEL_LENGTH = 150
  UUID_PATTERN = /\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z/i

  def initialize(encryptor:, existing_providers:, features:)
    @encryptor = encryptor
    @existing_by_id = existing_providers.index_by(&:id)
    @features = features
  end

  def normalize(input)
    payload = input.to_h.deep_stringify_keys
    providers = normalize_providers(payload['providers'])
    routing = normalize_routing(payload['routing'], providers)
    { 'providers' => providers, 'routing' => routing }
  end

  private

  def normalize_providers(entries)
    list = Array(entries)
    raise Psr::Ai::Settings::ValidationError, "Too many providers (max #{MAX_PROVIDERS})" if list.size > MAX_PROVIDERS

    seen_ids = {}
    list.map { |entry| normalize_provider(entry, seen_ids) }
  end

  def normalize_provider(entry, seen_ids)
    raise Psr::Ai::Settings::ValidationError, 'Invalid provider payload' unless entry.is_a?(Hash)

    id = resolve_provider_id(entry['id'], seen_ids)
    provider_type = validate_provider_type!(entry['provider_type'])
    base_url = validate_base_url!(entry['base_url'], provider_type)
    api_key = resolve_api_key!(entry['api_key'], @existing_by_id[id], base_url)

    build_persisted_provider(id: id, entry: entry, provider_type: provider_type, base_url: base_url, api_key: api_key)
  end

  def build_persisted_provider(id:, entry:, provider_type:, base_url:, api_key:)
    {
      'id' => id,
      'name' => validate_text!(entry['name'], field: 'Name', max: MAX_NAME_LENGTH),
      'provider_type' => provider_type,
      'base_url' => base_url,
      'default_model' => validate_text!(entry['default_model'], field: 'Default model', max: MAX_MODEL_LENGTH),
      'enabled' => ActiveModel::Type::Boolean.new.cast(entry.fetch('enabled', true)) == true,
      'encrypted_api_key' => @encryptor.encrypt(api_key, id)
    }
  end

  def resolve_provider_id(raw_id, seen_ids)
    id = raw_id.to_s.strip.presence || SecureRandom.uuid
    raise Psr::Ai::Settings::ValidationError, 'Invalid provider id' unless UUID_PATTERN.match?(id)
    raise Psr::Ai::Settings::ValidationError, 'Duplicate provider id' if seen_ids[id]

    seen_ids[id] = true
    id
  end

  def validate_provider_type!(raw_type)
    type = raw_type.to_s.strip
    return type if Psr::Ai::ProviderConfig::PROVIDER_TYPES.include?(type)

    raise Psr::Ai::Settings::ValidationError, "Unsupported provider type: #{type}"
  end

  def validate_base_url!(raw_url, provider_type)
    candidate = raw_url.to_s.strip.presence || Psr::Ai::ProviderConfig::DEFAULT_BASE_URLS[provider_type]
    Psr::Ai::EndpointValidator.validate!(candidate)
  end

  def resolve_api_key!(raw_key, existing, new_base_url)
    submitted = raw_key.to_s.strip
    return submitted if submitted.present?
    return existing.api_key if reusable_existing_key?(existing, new_base_url)

    raise Psr::Ai::Settings::ValidationError, 'API key is required when adding a provider or changing its host'
  end

  def reusable_existing_key?(existing, new_base_url)
    existing.present? &&
      existing.api_key.present? &&
      Psr::Ai::EndpointValidator.same_origin?(existing.base_url, new_base_url)
  end

  def validate_text!(value, field:, max:)
    text = value.to_s.strip
    raise Psr::Ai::Settings::ValidationError, "#{field} is required" if text.blank?
    raise Psr::Ai::Settings::ValidationError, "#{field} is too long" if text.length > max

    text
  end

  def normalize_routing(raw, persisted_providers)
    valid_ids = persisted_providers.each_with_object({}) { |item, acc| acc[item['id']] = true }
    routing_hash = raw.is_a?(Hash) ? raw : {}

    @features.each_with_object({}) do |feature, acc|
      acc[feature] = normalize_feature_route(routing_hash[feature], valid_ids)
    end
  end

  def normalize_feature_route(route, valid_ids)
    data = route.is_a?(Hash) ? route : {}
    primary_id = normalize_route_provider_id(data['provider_id'], valid_ids)
    return empty_route if primary_id.blank?

    fallback_id = normalize_route_provider_id(data['fallback_provider_id'], valid_ids)
    raise Psr::Ai::Settings::ValidationError, 'Fallback provider must differ from primary provider' if fallback_id == primary_id

    {
      'provider_id' => primary_id,
      'model' => validate_optional_model!(data['model']),
      'fallback_provider_id' => fallback_id,
      'fallback_model' => fallback_id.present? ? validate_optional_model!(data['fallback_model']) : ''
    }
  end

  def empty_route
    { 'provider_id' => '', 'model' => '', 'fallback_provider_id' => '', 'fallback_model' => '' }
  end

  def normalize_route_provider_id(raw_id, valid_ids)
    provider_id = raw_id.to_s.strip
    return '' if provider_id.blank?
    raise Psr::Ai::Settings::ValidationError, 'Referenced provider does not exist' unless valid_ids.key?(provider_id)

    provider_id
  end

  def validate_optional_model!(value)
    model = value.to_s.strip
    raise Psr::Ai::Settings::ValidationError, 'Model name is too long' if model.length > MAX_MODEL_LENGTH

    model
  end
end
