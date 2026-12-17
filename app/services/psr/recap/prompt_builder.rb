class Psr::Recap::PromptBuilder
  TIME_ZONE = 'America/Bahia'.freeze

  def initialize(conversation:, recap:, mode:)
    @conversation = conversation
    @contact = conversation.contact
    @recap = recap
    @mode = mode
  end

  def build(entries)
    sections = [metadata_section]
    sections << "Recap anterior:\n#{@recap.summary_text}" if @mode == :incremental
    sections << transcript_section(entries)
    if @mode == :incremental
      sections << 'Atualize o Recap anterior somente se as novas mensagens trouxerem mudanças relevantes; caso contrário retorne changed: false.'
    end
    sections.join("\n\n")
  end

  private

  def metadata_section
    now = Time.current.in_time_zone(TIME_ZONE).strftime('%Y-%m-%d %H:%M (%A)')
    labels = @conversation.cached_label_list_array.join(', ').presence || 'nenhuma'

    [
      "Data/hora atual (America/Bahia): #{now}",
      "Etapa do funil: #{funnel_stage_label}",
      "Temperatura do lead: #{lead_temperature}",
      *travel_date_lines,
      "Passeios padronizados para classificação de interesses: #{standardized_tours_line}",
      "Etiquetas: #{labels}",
      "Cliente: #{safe_contact_name}"
    ].join("\n")
  end

  def funnel_stage_label
    @conversation.psr_funnel_stage&.name.presence || 'não definida'
  end

  def travel_date_lines
    dates = Psr::TravelDates::DateNormalizer.contact_dates(@contact)
    [
      "Data de chegada: #{dates[Psr::TravelDates::DateNormalizer::START_KEY] || 'não informada'}",
      "Fim da viagem: #{dates[Psr::TravelDates::DateNormalizer::END_KEY] || 'não informada'}"
    ]
  end

  def standardized_tours_line
    Psr::Interests::CatalogService.prompt_names(@conversation.account).join(', ').presence || 'livre'
  end

  def lead_temperature
    attrs = @conversation.custom_attributes
    return 'não definida' unless attrs.is_a?(Hash)

    attrs[Psr::CommercialSetupService::TEMPERATURE_ATTRIBUTE_KEY].to_s.strip.presence || 'não definida'
  end

  def safe_contact_name
    return 'não identificado' unless @contact

    Contacts::PiiRedactor.safe_name(@contact.name, contact_id: @contact.id, phone_number: @contact.phone_number).presence || 'não identificado'
  end

  def transcript_section(entries)
    header = @mode == :incremental ? 'Novas mensagens desde o último Recap:' : 'Histórico da conversa (mais antiga para mais recente):'
    formatted = entries.map { |entry| "[#{entry[:created_at]}] #{entry[:sender]}: #{entry[:content]}" }.join("\n")
    "#{header}\n#{formatted}"
  end
end
