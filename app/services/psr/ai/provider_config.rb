class Psr::Ai::ProviderConfig
  PROVIDER_TYPES = %w[openai_compatible openai gemini anthropic].freeze
  REASONING_EFFORTS = %w[none minimal low medium high xhigh max].freeze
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

  attr_reader :id, :name, :provider_type, :base_url, :api_key, :model, :reasoning_effort, :enabled

  def initialize(attributes = {})
    attrs = attributes.to_h.stringify_keys
    assign_endpoint_attributes(attrs)
    assign_model_attributes(attrs)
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
    with_overrides(model: override_model)
  end

  def with_overrides(model: nil, reasoning_effort: nil)
    resolved_model = model.to_s.strip.presence || self.model
    resolved_effort = reasoning_effort.to_s.strip.downcase.presence || self.reasoning_effort
    return self if resolved_model == self.model && resolved_effort == self.reasoning_effort

    self.class.new(
      id: id,
      name: name,
      provider_type: provider_type,
      base_url: base_url,
      api_key: api_key,
      model: resolved_model,
      reasoning_effort: resolved_effort,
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
      'reasoning_effort' => reasoning_effort,
      'enabled' => enabled?,
      'has_api_key' => api_key.present?
    }
  end

  private

  def assign_endpoint_attributes(attrs)
    @id = attrs['id'].to_s
    @name = attrs['name'].to_s.strip
    @provider_type = attrs['provider_type'].to_s.strip
    @base_url = attrs['base_url'].to_s.strip.chomp('/')
    @api_key = attrs['api_key'].to_s
  end

  def assign_model_attributes(attrs)
    @model = (attrs['model'] || attrs['default_model']).to_s.strip
    @reasoning_effort = attrs['reasoning_effort'].to_s.strip.downcase
    @enabled = ActiveModel::Type::Boolean.new.cast(attrs.fetch('enabled', true))
  end
end
