class Psr::Copilot::ContextBuilder
  MESSAGE_LIMIT = 30
  MAX_TRANSCRIPT_CHARS = 24_000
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
    Psr::Ai::MessageContent.transcript_entries(
      @conversation,
      limit: MESSAGE_LIMIT,
      max_chars: MAX_TRANSCRIPT_CHARS,
      include_private: true,
      time_zone: TIME_ZONE
    )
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

    lines = [
      'Dados do contato:',
      "- Nome: #{@contact.name.presence || 'não informado'}",
      "- Telefone: #{@contact.phone_number.presence || 'não informado'}",
      "- E-mail: #{@contact.email.presence || 'não informado'}",
      "- Data de chegada (data_de_chegada): #{contact_dates[Psr::TravelDates::DateNormalizer::START_KEY] || 'não informada'}",
      "- Fim da viagem (fim_da_viagem): #{contact_dates[Psr::TravelDates::DateNormalizer::END_KEY] || 'não informada'}"
    ]
    append_saved_interests(lines)
    append_extra_attributes(lines)
    lines.join("\n")
  end

  def append_saved_interests(lines)
    interests = Array(@contact.additional_attributes&.dig('psr_travel_dates_meta', 'interests')).filter_map(&:presence)
    lines << "- Interesses registrados: #{interests.join(', ')}" if interests.any?
  end

  def append_extra_attributes(lines)
    attrs = @contact.custom_attributes.is_a?(Hash) ? @contact.custom_attributes : {}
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

  def transcript_section(entries)
    return 'Histórico da conversa: sem mensagens registradas.' if entries.empty?

    formatted = entries.map { |entry| "[#{entry[:created_at]}] #{entry[:sender]}: #{entry[:content]}" }.join("\n")
    "Histórico da conversa (mais antiga para mais recente):\n#{formatted}"
  end
end
