require 'rails_helper'

RSpec.describe Captain::PsrComposerSupport do
  let(:account) { create(:account) }
  let(:inbox) { create(:channel_api, account: account).inbox }
  let(:contact) { create(:contact, account: account) }
  let(:agent) { create(:user, account: account, name: 'Mariana Costa', role: :agent) }
  let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact) }
  let(:provider_id) { SecureRandom.uuid }
  let(:public_ip) { IPAddr.new('93.184.216.34') }

  before do
    InstallationConfig.where(name: 'CAPTAIN_OPEN_AI_API_KEY').destroy_all
    allow(SsrfFilter::DEFAULT_RESOLVER).to receive(:call).and_return([public_ip])
    allow(account).to receive(:feature_enabled?).and_call_original
    allow(account).to receive(:feature_enabled?).with('captain_tasks').and_return(true)
  end

  def configure_psr_composer!(api_key: 'sk-psr-composer-secret', enabled: true, provider_type: 'openai_compatible',
                              model: 'openai/gpt-6-luna', route_model: '')
    base_url = provider_type == 'openai_compatible' ? 'https://openrouter.ai/api/v1' : 'https://api.openai.com/v1'
    provider = {
      id: provider_id,
      name: 'OpenRouter PSR',
      provider_type: provider_type,
      base_url: base_url,
      default_model: model,
      api_key: api_key,
      enabled: enabled
    }
    Psr::Ai::Settings.new(account).save(
      providers: [provider],
      routing: { composer: { provider_id: provider_id, model: route_model } }
    )
  end

  def create_audio_message(transcript_text, created_at: Time.current)
    message = create(
      :message,
      account: account,
      inbox: inbox,
      conversation: conversation,
      sender: contact,
      message_type: :incoming,
      content: nil,
      created_at: created_at
    )
    attachment = message.attachments.create!(account: account, file_type: :audio)
    Ryze::AudioTranscription.create!(attachment: attachment, status: :completed, text: transcript_text)
    message
  end

  def capture_table_queries(table_pattern, &)
    queries = []
    subscriber = lambda do |_name, _started, _finished, _unique_id, payload|
      next if payload[:cached] || payload[:name] == 'SCHEMA'

      queries << payload[:sql] if payload[:sql].match?(table_pattern)
    end

    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record', &)
    queries
  end

  context 'when PSR composer provider is configured' do
    let(:mock_client) { instance_double(Psr::Ai::Client) }
    let(:captured_calls) { [] }

    before do
      configure_psr_composer!
      allow(Psr::Ai::Client).to receive(:for).with(account: account, feature: 'composer').and_return(mock_client)
      allow(mock_client).to receive(:chat) do |**kwargs|
        captured_calls << kwargs
        {
          content: 'Resposta gerada via PSR AI',
          raw_content: 'Resposta gerada via PSR AI',
          provider_id: provider_id,
          provider_name: 'OpenRouter PSR',
          model: 'openai/gpt-6-luna',
          usage: { input_tokens: 120, output_tokens: 45 }
        }
      end
    end

    it 'routes ReplySuggestionService through Psr::Ai::Client with PSR prompt and Whisper audio transcript' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Oi! Vamos para Porto Seguro em dezembro.')
      create_audio_message('Somos um casal e queremos passeio para Trancoso e Recife de Fora.')

      service = Captain::ReplySuggestionService.new(
        account: account,
        conversation_display_id: conversation.display_id,
        user: agent
      )

      result = service.perform

      expect(service.send(:api_key_configured?)).to be(true)
      expect(service.send(:counts_toward_usage?)).to be(false)
      expect(result).to include(
        message: 'Resposta gerada via PSR AI',
        usage: { 'prompt_tokens' => 120, 'completion_tokens' => 45, 'total_tokens' => 165 }
      )
      expect(result[:follow_up_context]).to include(event_name: 'reply_suggestion', last_response: 'Resposta gerada via PSR AI')
      expect(captured_calls.first[:system]).to include('Porto Seguro Roteiros', 'NUNCA invente preços')
      expect(captured_calls.first[:messages].first[:content]).to include('[Voice Message] Somos um casal e queremos passeio para Trancoso')
    end

    it 'routes SummaryService through Psr::Ai::Client with PSR tourism summary sections and Whisper transcript' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Chegamos dia 24/12 e voltamos dia 31/12.')
      create_audio_message('Estamos em 4 adultos com 2 crianças procurando passeio para Caraíva e transfer do aeroporto.')

      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      result = service.perform

      expect(result[:message]).to eq('Resposta gerada via PSR AI')
      expect(result[:usage]).to eq('prompt_tokens' => 120, 'completion_tokens' => 45, 'total_tokens' => 165)
      expect(captured_calls.first[:system]).to include(
        '**Intenção do cliente**',
        '**Interesses identificados**',
        '**Datas mencionadas**',
        '**Resumo da conversa**',
        '**Pendências / Próximos passos**'
      )
      expect(captured_calls.first[:messages].first[:content]).to include('[Voice Message] Estamos em 4 adultos com 2 crianças')
    end

    it 'routes RewriteService through Psr::Ai::Client and includes Whisper audio context on improve' do
      create_audio_message('Quero saber sobre o passeio de Arraial d Ajuda no dia 26/12.')

      service = Captain::RewriteService.new(
        account: account,
        content: 'oi temos arraial sim me fala quantas pessoas',
        operation: 'improve',
        conversation_display_id: conversation.display_id
      )

      result = service.perform

      expect(result[:message]).to eq('Resposta gerada via PSR AI')
      expect(result[:follow_up_context]).to include(event_name: 'improve', last_response: 'Resposta gerada via PSR AI')
      expect(captured_calls.first[:system]).to include('Porto Seguro Roteiros')
      expect(captured_calls.first[:system]).to include('[Voice Message] Quero saber sobre o passeio de Arraial')
      expect(captured_calls.first[:messages]).to eq([{ role: 'user', content: 'oi temos arraial sim me fala quantas pessoas' }])
    end

    it 'uses PSR Portuguese prompts for fix_spelling_grammar and tone rewrite operations' do
      grammar_service = Captain::RewriteService.new(
        account: account,
        content: 'nois vai confirma o paseio amanha',
        operation: 'fix_spelling_grammar',
        conversation_display_id: conversation.display_id
      )
      tone_service = Captain::RewriteService.new(
        account: account,
        content: 'Confirmo o passeio amanhã às 8h.',
        operation: 'straightforward',
        conversation_display_id: conversation.display_id
      )

      grammar_service.perform
      tone_service.perform

      expect(captured_calls[0][:system]).to include('Porto Seguro Roteiros', 'ortografia, gramática')
      expect(captured_calls[1][:system]).to include('Porto Seguro Roteiros', 'Claro, objetivo e direto ao ponto')
    end

    it 'routes FollowUpService through Psr::Ai::Client preserving message history and using Portuguese PSR prompt' do
      follow_up_context = {
        'event_name' => 'reply_suggestion',
        'original_context' => 'User: Quero passeio para Trancoso',
        'last_response' => 'Olá! Posso te ajudar com o roteiro para Trancoso.',
        'conversation_history' => [
          { 'role' => 'user', 'content' => 'Deixe mais curto' },
          { 'role' => 'assistant', 'content' => 'Olá! Vamos montar seu roteiro para Trancoso?' }
        ]
      }

      service = Captain::FollowUpService.new(
        account: account,
        follow_up_context: follow_up_context,
        user_message: 'Pergunte também a data da viagem',
        conversation_display_id: conversation.display_id
      )

      result = service.perform

      expect(result[:message]).to eq('Resposta gerada via PSR AI')
      expect(captured_calls.first[:system]).to include('Porto Seguro Roteiros', 'sugestão de resposta')
      expect(captured_calls.first[:messages].length).to eq(5)
      expect(captured_calls.first[:messages].last).to eq({ role: 'user', content: 'Pergunte também a data da viagem' })
      expect(result[:follow_up_context]['last_response']).to eq('Resposta gerada via PSR AI')
      expect(result[:follow_up_context]['conversation_history'].length).to eq(4)
    end

    it 'allows composer tasks even when captain_tasks feature flag is disabled' do
      allow(account).to receive(:feature_enabled?).with('captain_tasks').and_return(false)
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Quero conhecer Trancoso')

      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      result = service.perform

      expect(service.send(:captain_tasks_enabled?)).to be(true)
      expect(result[:error]).to be_nil
      expect(result[:message]).to eq('Resposta gerada via PSR AI')
    end

    it 'honors account language in PSR summary prompt with pt-BR fallback for Portuguese' do
      account.update!(locale: :en)
      english_service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      english_service.perform

      account.update!(locale: :pt_BR)
      pt_service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      pt_service.perform

      expect(captured_calls[0][:system]).to include('Escreva o resumo em english.')
      expect(captured_calls[1][:system]).to include('Escreva o resumo em português do Brasil (pt-BR).')
    end

    it 'uses PSR composer safe history limits and filters deleted messages' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Mensagem válida')
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'This message was deleted', content_attributes: { deleted: true })

      formatter = LlmFormatter::ConversationLlmFormatter.new(conversation)
      allow(LlmFormatter::ConversationLlmFormatter).to receive(:new).with(conversation).and_return(formatter)
      expect(formatter).to receive(:format).with(
        token_limit: described_class::PSR_COMPOSER_MAX_CHARS,
        max_messages: described_class::PSR_COMPOSER_MAX_MESSAGES
      ).and_call_original

      service = Captain::ReplySuggestionService.new(account: account, conversation_display_id: conversation.display_id, user: agent)
      service.perform

      expect(captured_calls.first[:messages].first[:content]).to include('User: Mensagem válida')
      expect(captured_calls.first[:messages].first[:content]).not_to include('This message was deleted')
    end

    it 'reports the real PSR model and provider metadata in LLM instrumentation' do
      configure_psr_composer!(route_model: 'google/gemini-2.5-flash')
      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)

      expect(Llm::FeatureRouter).not_to receive(:resolve)
      expect(service).to receive(:instrument_llm_call).with(
        hash_including(
          model: 'google/gemini-2.5-flash',
          metadata: hash_including(
            psr_provider_id: provider_id,
            psr_provider_name: 'OpenRouter PSR',
            psr_provider_type: 'openai_compatible'
          )
        )
      ).and_call_original

      service.perform
    end

    it 'strips Enterprise tools and search_documentation instructions for openai_compatible providers' do
      fake_tool = Object.new
      service = Captain::ReplySuggestionService.new(account: account, conversation_display_id: conversation.display_id, user: agent)
      allow(service).to receive(:prompt_variables).and_return(
        'channel_type' => 'Channel::Api',
        'agent_name' => agent.name,
        'has_search_tool' => true
      )

      expect(service).to receive(:instrument_llm_call).and_call_original
      service.send(:make_api_call, feature: 'editor', messages: [{ role: 'user', content: 'Oi' }], tools: [fake_tool])

      expect(captured_calls.first[:tools]).to eq([])
      expect(service.send(:system_prompt)).not_to include('search_documentation')
    end

    it 'forwards Enterprise tools when primary PSR provider is not openai_compatible' do
      configure_psr_composer!(provider_type: 'openai', model: 'gpt-4.1-mini')
      fake_tool = Object.new
      service = Captain::ReplySuggestionService.new(account: account, conversation_display_id: conversation.display_id, user: agent)
      allow(service).to receive(:prompt_variables).and_return(
        'channel_type' => 'Channel::Api',
        'agent_name' => agent.name,
        'has_search_tool' => true
      )

      service.send(:make_api_call, feature: 'editor', messages: [{ role: 'user', content: 'Oi' }], tools: [fake_tool])

      expect(captured_calls.first[:tools]).to eq([fake_tool])
      expect(service.send(:system_prompt)).to include('search_documentation')
    end

    it 'bypasses Cloud captain_responses quota limits and skips usage increments' do
      allow(ChatwootApp).to receive(:chatwoot_cloud?).and_return(true)
      allow(account).to receive(:usage_limits).and_return(
        agents: ChatwootApp.max_limit,
        inboxes: ChatwootApp.max_limit,
        captain: { responses: { current_available: 0 } }
      )
      expect(account).not_to receive(:increment_response_usage)

      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      result = service.perform

      expect(result[:error]).to be_nil
      expect(result[:message]).to eq('Resposta gerada via PSR AI')
    end
  end

  context 'when PSR composer fails during provider execution' do
    let(:mock_chat) { instance_double(RubyLLM::Chat) }
    let(:mock_context) { instance_double(RubyLLM::Context, chat: mock_chat) }

    before do
      configure_psr_composer!(api_key: 'sk-psr-composer-secret')
      allow(Llm::Config).to receive(:initialize!)
      allow(RubyLLM).to receive(:context).and_return(mock_context)
      allow(mock_chat).to receive(:with_instructions).and_return(mock_chat)
      allow(mock_chat).to receive(:ask).and_raise(StandardError, 'Unauthorized token sk-psr-composer-secret')
    end

    it 'rescues Psr::Ai::Client::Error and returns a sanitized error payload' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Quero orçamento')

      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      result = service.perform

      expect(result[:error]).to include('[REDACTED]')
      expect(result[:error]).not_to include('sk-psr-composer-secret')
      expect(result[:message]).to be_nil
      expect(result[:follow_up_context]).to be_nil
      expect(result[:request_messages]).to be_present
    end
  end

  context 'when preloading Whisper audio transcriptions' do
    before do
      [
        'Primeiro áudio sobre Trancoso',
        'Segundo áudio sobre Arraial d Ajuda',
        'Terceiro áudio sobre transfer do aeroporto'
      ].each_with_index do |transcript, index|
        create_audio_message(transcript, created_at: (10 - index).minutes.ago)
      end
    end

    it 'preloads attachments and Ryze transcriptions without N+1 in ConversationLlmFormatter full and limited modes' do
      limited_output = nil
      full_output = nil

      limited_queries = capture_table_queries(/FROM "(attachments|ryze_audio_transcriptions)"/) do
        limited_output = LlmFormatter::ConversationLlmFormatter.new(conversation.reload).format(token_limit: Captain::BaseTaskService::TOKEN_LIMIT)
      end

      full_queries = capture_table_queries(/FROM "(attachments|ryze_audio_transcriptions)"/) do
        full_output = LlmFormatter::ConversationLlmFormatter.new(conversation.reload).format(include_contact_details: false)
      end

      expect(limited_queries.count { |sql| sql.include?('FROM "attachments"') }).to eq(1)
      expect(limited_queries.count { |sql| sql.include?('FROM "ryze_audio_transcriptions"') }).to eq(1)
      expect(full_queries.count { |sql| sql.include?('FROM "attachments"') }).to eq(1)
      expect(full_queries.count { |sql| sql.include?('FROM "ryze_audio_transcriptions"') }).to eq(1)
      expect(limited_output).to include('[Voice Message] Primeiro áudio sobre Trancoso', '[Voice Message] Terceiro áudio sobre transfer do aeroporto')
      expect(full_output).to include('[Voice Message] Segundo áudio sobre Arraial d Ajuda')
    end

    it 'preloads attachments and Ryze transcriptions without N+1 in BaseTaskService#conversation_messages' do
      service = Captain::SummaryService.new(account: account, conversation_display_id: conversation.display_id)
      messages = nil

      queries = capture_table_queries(/FROM "(attachments|ryze_audio_transcriptions)"/) do
        messages = service.send(:conversation_messages)
      end

      expect(queries.count { |sql| sql.include?('FROM "attachments"') }).to eq(1)
      expect(queries.count { |sql| sql.include?('FROM "ryze_audio_transcriptions"') }).to eq(1)
      expect(messages.pluck(:content)).to eq(
        [
          '[Voice Message] Primeiro áudio sobre Trancoso',
          '[Voice Message] Segundo áudio sobre Arraial d Ajuda',
          '[Voice Message] Terceiro áudio sobre transfer do aeroporto'
        ]
      )
    end
  end

  context 'when PSR composer is not configured' do
    let(:mock_chat) { instance_double(RubyLLM::Chat) }
    let(:mock_context) { instance_double(RubyLLM::Context, chat: mock_chat) }
    let(:mock_response) { instance_double(RubyLLM::Message, content: 'Legacy OpenAI reply', tokens: RubyLLM::Tokens.new(input: 20, output: 10)) }
    let(:captured_instructions) { [] }

    before do
      allow(Integrations::Openai::KeyValidator).to receive(:valid?).and_return(true)
      create(:integrations_hook, account: account, app_id: 'openai', status: 'enabled', settings: { 'api_key' => 'legacy-hook-key' })
      allow(Llm::Config).to receive(:with_api_key).and_yield(mock_context)
      allow(mock_chat).to receive(:with_thinking).and_return(mock_chat)
      allow(mock_chat).to receive(:with_instructions) { |prompt| captured_instructions << prompt }
      allow(mock_chat).to receive(:ask).and_return(mock_response)
    end

    it 'falls back to the legacy OpenAI hook and upstream prompts' do
      create(:message, account: account, inbox: inbox, conversation: conversation, sender: contact,
                       message_type: :incoming, content: 'Hello, I need help')
      expect(Psr::Ai::Client).not_to receive(:for)

      service = Captain::ReplySuggestionService.new(
        account: account,
        conversation_display_id: conversation.display_id,
        user: agent
      )
      result = service.perform

      expect(result[:message]).to eq('Legacy OpenAI reply')
      expect(Llm::Config).to have_received(:with_api_key).with('legacy-hook-key', api_base: anything)
      expect(captured_instructions.first).to include('CHAT conversation')
      expect(captured_instructions.first).not_to include('Porto Seguro Roteiros')
    end
  end
end
