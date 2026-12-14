class Psr::Copilot::ContextBuilder
  PUBLIC_MESSAGE_LIMIT = 30
  PRIVATE_NOTE_LIMIT = 10
  MAX_TRANSCRIPT_CHARS = 24_000
  PRIVATE_NOTE_MAX_CHARS = 6_000
  MAX_CUSTOM_ATTRS = 15
  TIME_ZONE = 'America/Bahia'.freeze

  def initialize(conversation:, user:, viari_context_service: nil)
    @conversation = conversation
    @account = conversation.account
    @contact = conversation.contact
    @user = user
    @viari_context_service = viari_context_service
  end

  def build
    entries = fetch_transcript_entries
    viari = fetch_viari_context
    contact_dates = Psr::TravelDates::DateNormalizer.contact_dates(@contact)

    {
      text: assemble_sections(entries, viari, contact_dates),
      sources: {
        message_count: entries.size,
        audio_transcripts: entries.count { |entry| entry[:content].include?('[Voice Message]') },
        viari_linked: viari[:linked],
        travel_dates_present: contact_dates.values.any?(&:present?)
      }
    }
  end

  private

  def fetch_transcript_entries
    private_entries = fetch_private_note_entries
    private_chars = private_entries.sum { |entry| entry[:content].length }
    public_budget = [MAX_TRANSCRIPT_CHARS - private_chars, 0].max
    public_entries = Psr::Ai::MessageContent.transcript_entries(
      @conversation,
      limit: PUBLIC_MESSAGE_LIMIT,
      max_chars: public_budget,
      include_private: false,
      time_zone: TIME_ZONE
    )

    (public_entries + private_entries)
      .uniq { |entry| entry[:id] }
      .sort_by { |entry| [entry[:created_at], entry[:id]] }
  end

  def fetch_private_note_entries
    scope = @conversation.messages
                         .where(message_type: Psr::Ai::MessageContent::ELIGIBLE_MESSAGE_TYPES, private: true)
                         .not_forwarded
    messages = Psr::Ai::MessageContent.preload_for(scope).reorder(id: :desc).limit(PRIVATE_NOTE_LIMIT).to_a
    collect_private_entries(messages)
  end

  def collect_private_entries(messages)
    selected = []
    remaining = PRIVATE_NOTE_MAX_CHARS

    messages.each do |message|
      break if remaining <= 0

      entry = build_private_entry(message, remaining)
      next unless entry

      remaining -= entry[:content].length
      selected.prepend(entry)
    end

    selected
  end

  def build_private_entry(message, limit)
    return if message.deleted

    text = Psr::Ai::MessageContent.text_for(message)
    return if text.blank?

    {
      id: message.id,
      sender: "[Private Note] #{private_sender_label(message)}",
      role: 'assistant',
      private: true,
      content: text[0, limit],
      created_at: message.created_at.in_time_zone(TIME_ZONE).iso8601
    }
  end

  def private_sender_label(message)
    case message.sender_type
    when 'User' then 'Support Agent'
    when 'Contact' then 'User'
    else 'Bot'
    end
  end

  def fetch_viari_context
    service = @viari_context_service || Psr::Copilot::ViariContextService.new(conversation: @conversation, user: @user)
    service.call
  end

  def assemble_sections(entries, viari, contact_dates)
    sections = [
      conversation_section,
      contact_section(contact_dates),
      viari_section(viari),
      recap_section,
      transcript_section(entries)
    ].compact
    sections.join("\n\n")
  end

  def conversation_section
    now = Time.current.in_time_zone(TIME_ZONE).strftime('%Y-%m-%d %H:%M (%A)')
    labels = @conversation.cached_label_list_array.join(', ').presence || 'nenhuma'

    [
      "Data/hora atual (America/Bahia): #{now}",
      "Conversa ##{@conversation.display_id} | Status: #{@conversation.status} | Canal: #{@conversation.inbox&.channel_type}",
      "Inbox: #{@conversation.inbox&.name} | Atendente: #{@conversation.assignee&.name || 'não atribuído'} | Etiquetas: #{labels}"
    ].join("\n")
  end

  def contact_section(contact_dates)
    return 'Contato: não identificado' unless @contact

    can_view_phone = Contacts::PiiVisibility.can_view_phone?(user: @user, account: @account)
    lines = [
      'Dados do contato:',
      "- Nome: #{contact_display_name(can_view_phone)}",
      contact_phone_line(can_view_phone),
      "- E-mail: #{@contact.email.presence || 'não informado'}",
      "- Data de chegada (data_de_chegada): #{contact_dates[Psr::TravelDates::DateNormalizer::START_KEY] || 'não informada'}",
      "- Fim da viagem (fim_da_viagem): #{contact_dates[Psr::TravelDates::DateNormalizer::END_KEY] || 'não informada'}"
    ]
    append_saved_interests(lines)
    append_extra_attributes(lines, can_view_phone: can_view_phone)
    lines.join("\n")
  end

  def contact_display_name(can_view_phone)
    raw = if can_view_phone
            @contact.name
          else
            Contacts::PiiRedactor.safe_name(@contact.name, contact_id: @contact.id, phone_number: @contact.phone_number)
          end
    raw.presence || 'não informado'
  end

  def contact_phone_line(can_view_phone)
    return "- Telefone: #{@contact.phone_number.presence || 'não informado'}" if can_view_phone

    '- Telefone: restrito por política de privacidade (não informar nem inferir telefone do cliente)'
  end

  def append_saved_interests(lines)
    interests = Array(@contact.additional_attributes&.dig('psr_travel_dates_meta', 'interests')).filter_map(&:presence)
    lines << "- Interesses registrados: #{interests.join(', ')}" if interests.any?
  end

  def append_extra_attributes(lines, can_view_phone: true)
    attrs = @contact.custom_attributes.is_a?(Hash) ? @contact.custom_attributes : {}
    attrs = Contacts::PiiRedactor.redact_attributes(attrs, phone_number: @contact.phone_number) unless can_view_phone
    excluded = [Psr::TravelDates::DateNormalizer::START_KEY, Psr::TravelDates::DateNormalizer::END_KEY]
    attrs.except(*excluded).first(MAX_CUSTOM_ATTRS).each do |key, value|
      next if value.blank?

      lines << "- Atributo #{key}: #{value.to_s.truncate(200)}"
    end
  end

  def viari_section(viari)
    return if viari[:text].blank?

    "Resumo comercial do Viari (somente leitura):\n#{viari[:text]}"
  end

  def recap_section
    recap = @conversation.psr_conversation_recap
    return if recap&.summary_text.blank?

    "Resumo acumulado da conversa (Recap):\n#{recap.summary_text}"
  end

  def transcript_section(entries)
    return 'Histórico da conversa: sem mensagens registradas.' if entries.empty?

    formatted = entries.map { |entry| "[#{entry[:created_at]}] #{entry[:sender]}: #{entry[:content]}" }.join("\n")
    "Histórico da conversa (mais antiga para mais recente):\n#{formatted}"
  end
end
