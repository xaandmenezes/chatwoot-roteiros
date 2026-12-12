class LlmFormatter::ConversationLlmFormatter < LlmFormatter::DefaultLlmFormatter
  DEFAULT_LIMITED_MESSAGES = 100

  def format(config = {})
    sections = []
    sections << "Conversation ID: ##{@record.display_id}"
    sections << "Channel: #{@record.inbox.channel.name}"
    sections << "Created At: #{@record.created_at}"
    sections << 'Message History:'
    sections << if @record.messages.any?
                  build_messages(config)
                else
                  'No messages in this conversation'
                end

    sections << "Contact Details: #{@record.contact.to_llm_text}" if config[:include_contact_details]

    attributes = build_attributes
    if attributes.present?
      sections << 'Conversation Attributes:'
      sections << attributes
    end

    sections.join("\n")
  end

  private

  def build_messages(config = {})
    return "No messages in this conversation\n" if @record.messages.empty?

    scope = @record.messages.where.not(message_type: [:activity, :template]).not_forwarded
    scope = scope.where(private: false) unless config[:include_private_messages]
    messages = Psr::Ai::MessageContent.preload_for(scope)

    if config[:token_limit] || config[:max_messages]
      build_limited_messages(messages, config)
    else
      build_all_messages(messages, config)
    end
  end

  def build_all_messages(messages, config)
    message_text = ''
    messages.order(created_at: :asc).each do |message|
      next if skip_message?(message, config)

      message_text << format_message(message)
    end
    message_text
  end

  def build_limited_messages(messages, config)
    selected = []
    character_count = 0
    token_limit = config[:token_limit]

    messages.reorder(created_at: :desc, id: :desc).limit(resolved_message_limit(config)).each do |message|
      next if skip_message?(message, config)

      formatted = format_message(message)
      break if token_limit && character_count + formatted.length > token_limit

      selected.prepend(formatted)
      character_count += formatted.length
    end

    selected.join
  end

  def resolved_message_limit(config)
    max_messages = config[:max_messages].to_i
    return max_messages if max_messages.positive?

    DEFAULT_LIMITED_MESSAGES
  end

  def skip_message?(message, config)
    message.deleted || (message.private? && !config[:include_private_messages])
  end

  def format_message(message)
    sender = case message.sender_type
             when 'User'
               'Support Agent'
             when 'Contact'
               'User'
             else
               'Bot'
             end
    sender = "[Private Note] #{sender}" if message.private?
    "#{sender}: #{message.content_for_llm}\n"
  end

  def build_attributes
    attributes = @record.account.custom_attribute_definitions.with_attribute_model('conversation_attribute').map do |attribute|
      "#{attribute.attribute_display_name}: #{@record.custom_attributes[attribute.attribute_key]}"
    end
    attributes.join("\n")
  end
end
