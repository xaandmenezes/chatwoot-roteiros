class Psr::Ai::ProviderConfig
  PROVIDER_TYPES = %w[openai_compatible openai gemini anthropic].freeze
  DEFAULT_BASE_URLS = {
    'openai_compatible' => '',
    'openai' => 'https://api.openai.com/v1',
    'gemini' => 'https://generativelanguage.googleapis.com/v1beta',
    'anthropic' => 'https://api.anthropic.com'
  }.freeze
  RUBY_LLM_PROVIDERS = {
    'openai_compatible' => :openai,
    'openai' => :openai,
    'gemini' => :gemini,
    'anthropic' => :anthropic
  }.freeze

  attr_reader :id, :name, :provider_type, :base_url, :api_key, :model, :enabled

  def initialize(attributes = {})
    attrs = attributes.to_h.stringify_keys
    @id = attrs['id'].to_s
    @name = attrs['name'].to_s.strip
    @provider_type = attrs['provider_type'].to_s.strip
    @base_url = attrs['base_url'].to_s.strip.chomp('/')
    @api_key = attrs['api_key'].to_s
    @model = (attrs['model'] || attrs['default_model']).to_s.strip
    @enabled = ActiveModel::Type::Boolean.new.cast(attrs.fetch('enabled', true))
  end

  def enabled?
    @enabled == true
  end

  def ready?
    enabled? && api_key.present? && model.present? && base_url.present?
  end

  def ruby_llm_provider
    RUBY_LLM_PROVIDERS.fetch(provider_type)
  end

  def with_model(override_model)
    resolved = override_model.to_s.strip.presence || model
    return self if resolved == model

    self.class.new(
      id: id,
      name: name,
      provider_type: provider_type,
      base_url: base_url,
      api_key: api_key,
      model: resolved,
      enabled: enabled?
    )
  end

  def public_attributes
    {
      'id' => id,
      'name' => name,
      'provider_type' => provider_type,
      'base_url' => base_url,
      'default_model' => model,
      'enabled' => enabled?,
      'has_api_key' => api_key.present?
    }
  end
end
