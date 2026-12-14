require 'ruby_llm'

class Psr::Ai::Client
  class Error < StandardError; end
  class NotConfiguredError < Error; end
  class RequestError < Error; end

  DEFAULT_TIMEOUT = 30

  def self.for(account:, feature:)
    providers = Psr::Ai::Settings.new(account).resolve_for(feature)
    new(account: account, feature: feature, providers: providers)
  end

  def initialize(account:, feature: nil, providers: [])
    @account = account
    @feature = feature.to_s
    @providers = Array(providers).compact
  end

  def configured?
    @providers.any?(&:ready?)
  end

  def chat(messages:, **options)
    active_providers = @providers.select(&:ready?)
    raise NotConfiguredError, 'No AI provider configured for this feature' if active_providers.empty?

    normalized_messages = Array(messages).filter_map { |msg| normalize_message(msg) }
    raise ArgumentError, 'At least one message is required' if normalized_messages.empty?

    execute_with_fallback(active_providers, normalized_messages, options)
  end

  private

  def execute_with_fallback(active_providers, normalized_messages, options)
    last_error = nil

    active_providers.each do |provider|
      return invoke_provider(provider, normalized_messages, options)
    rescue StandardError => e
      last_error = sanitize_error(e.message, provider.api_key)
      log_provider_failure(provider, e.class, last_error)
    end

    raise RequestError, last_error.presence || 'AI provider request failed'
  end

  def log_provider_failure(provider, error_class, error_message)
    feature_label = @feature.presence || 'direct'
    Rails.logger.warn(
      "[PSR::AI] Provider #{provider.id} (#{provider.provider_type}) failed for account #{@account.id} " \
      "feature=#{feature_label}: #{error_class} - #{error_message}"
    )
  end

  def invoke_provider(provider, normalized_messages, options)
    validated_url = Psr::Ai::EndpointValidator.validate!(provider.base_url)
    Llm::Config.initialize!
    context = build_context(provider, validated_url, options.fetch(:timeout, DEFAULT_TIMEOUT))
    response = execute_chat_request(context, provider, normalized_messages, options)

    build_result(provider, response, schema: options[:schema])
  end

  def execute_chat_request(context, provider, normalized_messages, options)
    run_chat_turn(context, provider, normalized_messages, options)
  rescue StandardError => e
    raise unless Psr::Ai::SchemaFallback.retryable?(provider, options, e)

    run_chat_turn(context, provider, normalized_messages, Psr::Ai::SchemaFallback.degraded_options(options))
  end

  def run_chat_turn(context, provider, normalized_messages, options)
    llm_chat = build_chat(context, provider, options)
    append_history(llm_chat, normalized_messages)
    llm_chat.ask(normalized_messages.last[:content])
  end

  def build_context(provider, validated_url, timeout)
    RubyLLM.context do |config|
      config.request_timeout = timeout if config.respond_to?(:request_timeout=)
      config.max_retries = 0 if config.respond_to?(:max_retries=)
      apply_provider_credentials(config, provider, validated_url)
    end
  end

  def apply_provider_credentials(config, provider, validated_url)
    case provider.provider_type
    when 'openai', 'openai_compatible'
      configure_openai(config, provider.api_key, validated_url)
    when 'gemini'
      config.gemini_api_key = provider.api_key
      config.gemini_api_base = validated_url if config.respond_to?(:gemini_api_base=)
    when 'anthropic'
      config.anthropic_api_key = provider.api_key
      config.anthropic_api_base = validated_url if config.respond_to?(:anthropic_api_base=)
    end
  end

  def configure_openai(config, api_key, validated_url)
    config.openai_api_key = api_key
    config.openai_api_base = validated_url
    config.openai_protocol = :chat_completions if config.respond_to?(:openai_protocol=)
  end

  def build_chat(context, provider, options)
    llm_chat = context.chat(model: provider.model, provider: provider.ruby_llm_provider, assume_model_exists: true)
    llm_chat = llm_chat.with_instructions(options[:system]) if options[:system].present?
    llm_chat = llm_chat.with_temperature(options[:temperature]) unless options[:temperature].nil?
    llm_chat = apply_reasoning_effort(llm_chat, provider, options)
    llm_chat = llm_chat.with_schema(options[:schema]) if options[:schema].present?
    Array(options[:tools]).each { |tool| llm_chat = llm_chat.with_tools(tool) }
    llm_chat
  end

  def apply_reasoning_effort(llm_chat, provider, options)
    effort = options[:reasoning_effort].to_s.strip.downcase.presence || provider.reasoning_effort.presence
    return llm_chat if effort.blank?
    return disable_gemini_thinking(llm_chat) if provider.provider_type == 'gemini' && effort == 'none'

    llm_chat.with_thinking(effort: effort.to_sym)
  end

  def disable_gemini_thinking(llm_chat)
    llm_chat.with_provider_options(
      generationConfig: {
        thinkingConfig: {
          includeThoughts: false,
          thinkingBudget: 0
        }
      }
    )
  end

  def append_history(llm_chat, normalized_messages)
    return if normalized_messages.length <= 1

    normalized_messages[0...-1].each { |msg| llm_chat.add_message(role: msg[:role].to_sym, content: msg[:content]) }
  end

  def normalize_message(msg)
    return unless msg.is_a?(Hash)

    data = msg.stringify_keys
    role = data['role'].to_s.strip
    content = data['content'].to_s
    return if role.blank? || content.blank? || role == 'system'

    { role: role, content: content }
  end

  def build_result(provider, response, schema:)
    tokens = response.respond_to?(:tokens) ? response.tokens : nil
    {
      content: parsed_content(response, schema),
      raw_content: response.content,
      provider_id: provider.id,
      provider_name: provider.name,
      model: provider.model,
      usage: { input_tokens: tokens&.input, output_tokens: tokens&.output }.compact
    }
  end

  def parsed_content(response, schema)
    return response.parsed.presence || response.content if schema.present? && response.respond_to?(:parsed)

    response.content
  end

  def sanitize_error(message, secret)
    cleaned = message.to_s
    cleaned = cleaned.gsub(secret, '[REDACTED]') if secret.present?
    cleaned.truncate(300)
  end
end
