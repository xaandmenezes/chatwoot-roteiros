module Captain::PsrComposerSupport
  PSR_COMPOSER_FEATURE = 'composer'.freeze
  PSR_PROMPTS_DIR = 'lib/psr/ai_prompts'.freeze
  PSR_COMPOSER_MAX_CHARS = 28_000
  PSR_COMPOSER_MAX_MESSAGES = 50

  private

  def psr_composer_providers
    return @psr_composer_providers if defined?(@psr_composer_providers)

    @psr_composer_providers = use_account_openai_hook? ? Psr::Ai::Settings.new(account).resolve_for(PSR_COMPOSER_FEATURE) : []
  end

  def psr_composer_provider_configured?
    psr_composer_providers.any?
  end

  def psr_primary_composer_provider
    psr_composer_providers.first
  end

  def psr_primary_composer_model
    psr_primary_composer_provider&.model
  end

  def psr_composer_supports_tools?
    provider = psr_primary_composer_provider
    provider.present? && provider.provider_type != 'openai_compatible'
  end

  def psr_composer_tools(tools)
    psr_composer_supports_tools? ? Array(tools) : []
  end

  def resolved_llm_tools(tools)
    psr_composer_provider_configured? ? psr_composer_tools(tools) : tools
  end

  def llm_request_metadata(model:, feature: nil)
    return psr_instrumentation_metadata if psr_composer_provider_configured?

    Captain::ResponsesConfig.request_metadata(model: model, feature: feature)
  end

  def psr_instrumentation_metadata
    provider = psr_primary_composer_provider
    return {} unless provider

    {
      psr_provider_id: provider.id,
      psr_provider_name: provider.name,
      psr_provider_type: provider.provider_type,
      reasoning_effort: provider.reasoning_effort.presence
    }.compact
  end

  def psr_composer_formatter_options(extra = {})
    base = if psr_composer_provider_configured?
             { token_limit: PSR_COMPOSER_MAX_CHARS, max_messages: PSR_COMPOSER_MAX_MESSAGES }
           else
             { token_limit: Captain::BaseTaskService::TOKEN_LIMIT }
           end
    base.merge(extra)
  end

  def composer_prompt_from_file(file_name)
    psr_composer_provider_configured? ? psr_prompt_from_file(file_name) : prompt_from_file(file_name)
  end

  def execute_llm_request(model:, messages:, schema: nil, tools: [], feature: nil)
    return execute_psr_composer_request(messages: messages, schema: schema, tools: tools) if psr_composer_provider_configured?

    execute_ruby_llm_request(model: model, messages: messages, schema: schema, tools: tools, feature: feature)
  end

  def execute_psr_composer_request(messages:, schema: nil, tools: [])
    system_prompt = extract_system_prompt(messages)
    non_system_messages = extract_non_system_messages(messages)
    return { error: 'No conversation messages provided', error_code: 400, request_messages: messages } if non_system_messages.empty?

    result = Psr::Ai::Client.for(account: account, feature: PSR_COMPOSER_FEATURE).chat(
      messages: non_system_messages, system: system_prompt, schema: schema, tools: psr_composer_tools(tools)
    )
    { message: result[:content], usage: format_psr_usage(result[:usage]), request_messages: messages }
  rescue Psr::Ai::Client::Error => e
    { error: e.message, request_messages: messages }
  end

  def psr_prompt_from_file(file_name)
    Rails.root.join(PSR_PROMPTS_DIR, "#{file_name}.liquid").read
  end

  def extract_system_prompt(messages)
    messages.filter_map { |msg| message_content(msg).presence if message_role(msg) == 'system' }.join("\n\n").presence
  end

  def extract_non_system_messages(messages)
    messages.reject { |msg| message_role(msg) == 'system' || message_content(msg).blank? }
  end

  def message_role(message)
    (message[:role] || message['role']).to_s.strip
  end

  def message_content(message)
    (message[:content] || message['content']).to_s
  end

  def format_psr_usage(raw_usage)
    return {} unless raw_usage.is_a?(Hash)

    input_tokens = raw_usage[:input_tokens]
    output_tokens = raw_usage[:output_tokens]
    total_tokens = psr_total_tokens(input_tokens, output_tokens)
    { 'prompt_tokens' => input_tokens, 'completion_tokens' => output_tokens, 'total_tokens' => total_tokens }.compact
  end

  def psr_total_tokens(input_tokens, output_tokens)
    return if input_tokens.nil? && output_tokens.nil?

    input_tokens.to_i + output_tokens.to_i
  end
end
