module Captain::PsrComposerSupport
  PSR_COMPOSER_FEATURE = 'composer'.freeze
  PSR_PROMPTS_DIR = 'lib/psr/ai_prompts'.freeze

  private

  def psr_composer_provider_configured?
    return @psr_composer_provider_configured if defined?(@psr_composer_provider_configured)

    @psr_composer_provider_configured = use_account_openai_hook? && Psr::Ai::Settings.new(account).configured_for?(PSR_COMPOSER_FEATURE)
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
      messages: non_system_messages,
      system: system_prompt,
      schema: schema,
      tools: tools
    )

    {
      message: result[:content],
      usage: format_psr_usage(result[:usage]),
      request_messages: messages
    }
  rescue Psr::Ai::Client::Error => e
    { error: e.message, request_messages: messages }
  end

  def psr_prompt_from_file(file_name)
    Rails.root.join(PSR_PROMPTS_DIR, "#{file_name}.liquid").read
  end

  def extract_system_prompt(messages)
    prompts = messages.filter_map do |message|
      next unless message_role(message) == 'system'

      message_content(message).presence
    end
    prompts.join("\n\n").presence
  end

  def extract_non_system_messages(messages)
    messages.reject { |message| message_role(message) == 'system' || message_content(message).blank? }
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

    {
      'prompt_tokens' => input_tokens,
      'completion_tokens' => output_tokens,
      'total_tokens' => total_tokens
    }.compact
  end

  def psr_total_tokens(input_tokens, output_tokens)
    return if input_tokens.nil? && output_tokens.nil?

    input_tokens.to_i + output_tokens.to_i
  end
end
