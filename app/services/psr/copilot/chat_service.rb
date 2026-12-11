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

  def initialize(conversation:, user:, client: nil, context_builder: nil, thread_store: nil)
    @conversation = conversation
    @account = conversation.account
    @user = user
    @client = client
    @context_builder = context_builder
    @thread_store = thread_store
  end

  def call(message: nil, thread_id: nil, quick_action: nil)
    user_message = resolve_user_message(message, quick_action)
    ai_client = resolve_client
    raise Psr::Ai::Client::NotConfiguredError, 'No AI provider configured for copilot' unless ai_client.configured?

    context = build_context
    existing_thread = store.find(thread_id)
    response = invoke_llm(ai_client, existing_thread, context[:text], user_message)
    normalized = Psr::Copilot::ResponseNormalizer.new(contact: @conversation.contact).normalize(response[:content])

    persist_exchange(existing_thread, user_message, normalized, response, context[:sources])
  end

  private

  def resolve_user_message(message, quick_action)
    raw = message.to_s.strip.presence || QUICK_ACTIONS[quick_action.to_s]
    raise ArgumentError, 'Message cannot be blank' if raw.blank?

    raw.truncate(MAX_USER_MESSAGE_CHARS)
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
