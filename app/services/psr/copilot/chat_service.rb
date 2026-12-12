class Psr::Copilot::ChatService
  FEATURE = 'copilot'.freeze
  PROMPT_PATH = 'lib/psr/ai_prompts/copilot.liquid'.freeze
  MAX_USER_MESSAGE_CHARS = 2_000
  MAX_HISTORY_MESSAGES = 10

  QUICK_ACTIONS = {
    'summarize_interests' => 'Resuma esta conversa destacando intenção do cliente, interesses em passeios/destinos, perfil do grupo, ' \
                             'datas mencionadas e pendências, preparando também uma nota privada limpa.',
    'suggest_reply' => 'Sugira a melhor próxima resposta para eu enviar ao cliente com base no histórico completo e nos áudios.',
    'extract_travel_dates' => 'Identifique as datas exatas de chegada e fim da viagem citadas na conversa e liste os interesses do cliente.',
    'shift_handoff' => 'Prepare uma nota privada de passagem de turno com contexto, o que já foi tratado, datas de viagem e próximos passos.'
  }.freeze

  QUICK_ACTION_LABELS = {
    'summarize_interests' => 'Resumir conversa e interesses',
    'suggest_reply' => 'Sugerir próxima resposta',
    'extract_travel_dates' => 'Extrair datas da viagem',
    'shift_handoff' => 'Preparar nota de passagem de turno'
  }.freeze

  def initialize(conversation:, user:, client: nil, context_builder: nil, thread_store: nil)
    @conversation = conversation
    @account = conversation.account
    @user = user
    @client = client
    @context_builder = context_builder
    @thread_store = thread_store
  end

  def call(message: nil, thread_id: nil, quick_action: nil)
    prompt = resolve_prompt(message, quick_action)
    ai_client = resolve_client
    raise Psr::Ai::Client::NotConfiguredError, 'No AI provider configured for copilot' unless ai_client.configured?

    context = build_context
    existing_thread = store.find(thread_id)
    response = invoke_llm(ai_client, existing_thread, context[:text], prompt[:llm_content])
    normalized = normalize_response(response[:content])

    persist_exchange(existing_thread, prompt[:display_content], normalized, response, context[:sources])
  end

  private

  def resolve_prompt(message, quick_action)
    cleaned = message.to_s.strip
    if cleaned.present?
      truncated = cleaned.truncate(MAX_USER_MESSAGE_CHARS)
      return { llm_content: truncated, display_content: truncated }
    end

    action_key = quick_action.to_s
    prompt_text = QUICK_ACTIONS[action_key]
    raise ArgumentError, 'Message cannot be blank' if prompt_text.blank?

    { llm_content: prompt_text, display_content: QUICK_ACTION_LABELS.fetch(action_key, prompt_text) }
  end

  def normalize_response(raw_content)
    Psr::Copilot::ResponseNormalizer.new(
      contact: @conversation.contact,
      is_group: Psr::MessageEligibility.group_conversation?(@conversation)
    ).normalize(raw_content)
  end

  def resolve_client
    @client || Psr::Ai::Client.for(account: @account, feature: FEATURE)
  end

  def store
    @store ||= @thread_store || Psr::Copilot::ThreadStore.new(account: @account, conversation: @conversation, user: @user)
  end

  def build_context
    builder = @context_builder || Psr::Copilot::ContextBuilder.new(conversation: @conversation, user: @user)
    builder.build
  end

  def invoke_llm(ai_client, existing_thread, context_text, user_message)
    ai_client.chat(
      system: render_system_prompt(context_text),
      schema: Psr::Copilot::ResponseSchema,
      messages: build_llm_messages(existing_thread, user_message)
    )
  end

  def render_system_prompt(context_text)
    template = Rails.root.join(PROMPT_PATH).read
    Liquid::Template.parse(template).render(
      'language' => @account.locale_english_name,
      'context' => context_text
    )
  end

  def build_llm_messages(existing_thread, user_message)
    history = Array(existing_thread&.dig('messages')).last(MAX_HISTORY_MESSAGES).filter_map do |entry|
      role = entry['role'].to_s
      content = entry['content'].to_s.strip
      next unless %w[user assistant].include?(role) && content.present?

      { role: role, content: content }
    end

    history + [{ role: 'user', content: user_message }]
  end

  def persist_exchange(existing_thread, user_message, normalized, response, sources)
    metadata = {
      'provider_id' => response[:provider_id],
      'provider_name' => response[:provider_name],
      'model' => response[:model],
      'context_sources' => sources
    }.compact

    stored = store.append_exchange(
      thread_id: existing_thread&.dig('id'),
      user_content: user_message,
      assistant_content: normalized[:answer],
      actions: normalized[:actions],
      metadata: metadata
    )

    {
      thread: stored[:thread],
      user_message: stored[:user_message],
      assistant_message: stored[:assistant_message],
      context_sources: sources
    }
  end
end
