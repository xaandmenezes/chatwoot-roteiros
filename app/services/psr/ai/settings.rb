class Psr::Ai::Settings
  class ValidationError < StandardError; end

  KEY = 'psr_ai_settings'.freeze
  FEATURES = %w[composer travel_dates copilot recap].freeze
  AUTO_RECAP_ENABLED_ENV_KEY = 'PSR_AI_AUTO_RECAP_ENABLED'.freeze
  DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT = 150
  MIN_RECAP_DAILY_ACCOUNT_LIMIT = 1
  MAX_RECAP_DAILY_ACCOUNT_LIMIT = 5_000
  MAX_PROVIDERS = Psr::Ai::SettingsPayloadNormalizer::MAX_PROVIDERS

  def initialize(account)
    @account = account
    @encryptor = Psr::Ai::CredentialEncryptor.new(account)
  end

  def public_settings
    loaded, unreadable_ids = partition_providers
    {
      'providers' => loaded.map(&:public_attributes),
      'unreadable_provider_ids' => unreadable_ids,
      'routing' => public_routing,
      'automation' => public_automation,
      'features' => FEATURES,
      'provider_types' => Psr::Ai::ProviderConfig::PROVIDER_TYPES,
      'reasoning_efforts' => Psr::Ai::ProviderConfig::REASONING_EFFORTS,
      'default_base_urls' => Psr::Ai::ProviderConfig::DEFAULT_BASE_URLS
    }
  end

  def providers
    partition_providers.first
  end

  def find_provider(provider_id)
    providers.find { |provider| provider.id == provider_id.to_s }
  end

  def resolve_for(feature)
    feature_key = feature.to_s
    raise ArgumentError, "Unknown PSR AI feature: #{feature_key}" unless FEATURES.include?(feature_key)

    route = raw_routing[feature_key]
    return [] unless route.is_a?(Hash)

    candidates = [
      resolve_candidate(route['provider_id'], route['model'], route['reasoning_effort']),
      resolve_candidate(route['fallback_provider_id'], route['fallback_model'], route['fallback_reasoning_effort'])
    ].compact

    candidates.uniq { |candidate| [candidate.id, candidate.model, candidate.reasoning_effort] }
  end

  def configured_for?(feature)
    resolve_for(feature).any?
  end

  def feature_configured_fast?(feature)
    feature_key = feature.to_s
    raise ArgumentError, "Unknown PSR AI feature: #{feature_key}" unless FEATURES.include?(feature_key)

    route = raw_routing[feature_key]
    return false unless route.is_a?(Hash)

    providers_by_id = raw_providers.index_by { |entry| entry['id'].to_s }
    candidate_ids = [route['provider_id'], route['fallback_provider_id']].filter_map { |id| id.to_s.strip.presence }
    candidate_ids.any? { |id| raw_provider_ready?(providers_by_id[id]) }
  end

  def auto_travel_dates_enabled?
    automation = raw_automation
    return ActiveModel::Type::Boolean.new.cast(automation['auto_travel_dates_enabled']) == true if automation.key?('auto_travel_dates_enabled')

    ENV[Psr::TravelDates::AutoTriggerService::ENABLED_ENV_KEY] == 'true'
  end

  def auto_recap_enabled?
    automation = raw_automation
    return ActiveModel::Type::Boolean.new.cast(automation['auto_recap_enabled']) == true if automation.key?('auto_recap_enabled')

    ENV[AUTO_RECAP_ENABLED_ENV_KEY] == 'true'
  end

  def recap_daily_account_limit
    automation = raw_automation
    return DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT unless automation.key?('recap_daily_account_limit')

    value = Integer(automation['recap_daily_account_limit'].to_s, 10, exception: false)
    return value if value&.between?(MIN_RECAP_DAILY_ACCOUNT_LIMIT, MAX_RECAP_DAILY_ACCOUNT_LIMIT)

    DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT
  end

  def save(input)
    normalized = Psr::Ai::SettingsPayloadNormalizer.new(
      encryptor: @encryptor,
      existing_providers: providers,
      features: FEATURES,
      existing_automation: raw_automation
    ).normalize(input)

    @account.with_lock do
      @account.update!(internal_attributes: @account.internal_attributes.merge(KEY => normalized))
    end
    public_settings
  end

  private

  def stored_data
    raw = @account.internal_attributes[KEY]
    raw.is_a?(Hash) ? raw : {}
  end

  def raw_providers
    Array(stored_data['providers']).select { |entry| entry.is_a?(Hash) }
  end

  def raw_routing
    routing = stored_data['routing']
    routing.is_a?(Hash) ? routing : {}
  end

  def raw_automation
    automation = stored_data['automation']
    automation.is_a?(Hash) ? automation : {}
  end

  def public_automation
    {
      'auto_travel_dates_enabled' => auto_travel_dates_enabled?,
      'auto_recap_enabled' => auto_recap_enabled?,
      'recap_daily_account_limit' => recap_daily_account_limit
    }
  end

  def public_routing
    FEATURES.each_with_object({}) do |feature, acc|
      route = raw_routing[feature].is_a?(Hash) ? raw_routing[feature] : {}
      acc[feature] = {
        'provider_id' => route['provider_id'].to_s,
        'model' => route['model'].to_s,
        'reasoning_effort' => route['reasoning_effort'].to_s,
        'fallback_provider_id' => route['fallback_provider_id'].to_s,
        'fallback_model' => route['fallback_model'].to_s,
        'fallback_reasoning_effort' => route['fallback_reasoning_effort'].to_s
      }
    end
  end

  def partition_providers
    loaded = []
    unreadable_ids = []

    raw_providers.each do |entry|
      provider = build_provider_config(entry)
      if provider
        loaded << provider
      else
        provider_id = entry['id'].to_s
        unreadable_ids << provider_id if provider_id.present?
      end
    end

    [loaded, unreadable_ids]
  end

  def raw_provider_ready?(entry)
    return false unless entry.is_a?(Hash)

    enabled = ActiveModel::Type::Boolean.new.cast(entry.fetch('enabled', true)) == true
    enabled &&
      entry['encrypted_api_key'].present? &&
      entry['default_model'].to_s.strip.present? &&
      entry['base_url'].to_s.strip.present?
  end

  def build_provider_config(entry)
    provider_id = entry['id'].to_s
    api_key = @encryptor.decrypt(entry['encrypted_api_key'], provider_id)
    Psr::Ai::ProviderConfig.new(entry.merge('id' => provider_id, 'api_key' => api_key))
  rescue ActiveSupport::MessageEncryptor::InvalidMessage, KeyError
    Rails.logger.warn("[PSR::AI] Skipping unreadable provider #{provider_id} for account #{@account.id}")
    nil
  end

  def resolve_candidate(provider_id, model_override, reasoning_effort_override = nil)
    return if provider_id.blank?

    provider = find_provider(provider_id)
    return unless provider&.ready?

    candidate = provider.with_overrides(model: model_override, reasoning_effort: reasoning_effort_override)
    candidate if candidate.ready?
  end
end
