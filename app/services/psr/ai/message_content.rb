class Psr::Ai::MessageContent
  DEFAULT_MESSAGE_LIMIT = 20
  DEFAULT_MAX_CHARS = 60_000
  DEFAULT_TIME_ZONE = 'America/Bahia'.freeze
  ELIGIBLE_MESSAGE_TYPES = %w[incoming outgoing].freeze

  def self.text_for(message)
    return message.content if message.content.present?

    transcription = audio_transcription_for(message)
    return "[Voice Message] #{transcription}" if transcription.present?

    '[Attachment]' if message.attachments.any?
  end

  def self.preload_for(relation)
    relation.includes(attachments: :ryze_audio_transcription)
  end

  def self.transcript_entries(conversation, **options)
    return Psr::Ai::TranscriptWindow.new(conversation, **options).entries if options[:preserve_head]

    limit = options.fetch(:limit, DEFAULT_MESSAGE_LIMIT)
    max_chars = options.fetch(:max_chars, DEFAULT_MAX_CHARS)
    include_private = options.fetch(:include_private, false)
    time_zone = options.fetch(:time_zone, DEFAULT_TIME_ZONE)

    collect_entries(
      preload_for(eligible_messages_scope(conversation, include_private: include_private))
        .reorder(created_at: :desc, id: :desc)
        .limit(limit)
        .to_a,
      max_chars,
      time_zone
    )
  end

  def self.collect_entries(messages, max_chars, time_zone)
    selected = []
    remaining = max_chars

    messages.each do |message|
      break if remaining <= 0

      entry = build_entry(message, remaining, time_zone)
      next unless entry

      remaining -= entry[:content].length
      selected.prepend(entry)
    end

    selected
  end

  def self.audio_transcription_for(message)
    audio_attachments_for(message).filter_map { |attachment| attachment_transcription_text(attachment) }.join(' ').presence
  end

  def self.audio_attachments_for(message)
    if message.attachments.loaded?
      message.attachments.select(&:audio?)
    else
      message.attachments.where(file_type: :audio).includes(:ryze_audio_transcription)
    end
  end

  def self.attachment_transcription_text(attachment)
    ryze_text = ryze_transcription_text(attachment)
    return ryze_text if ryze_text.present?

    attachment.meta&.dig('transcribed_text').to_s.strip.presence
  end

  def self.ryze_transcription_text(attachment)
    transcription = attachment.ryze_audio_transcription
    return unless transcription&.completed?

    transcription.text.to_s.strip.presence
  end

  def self.eligible_messages_scope(conversation, include_private:)
    scope = conversation.messages.where(message_type: ELIGIBLE_MESSAGE_TYPES).not_forwarded
    scope = scope.where(private: false) unless include_private
    scope
  end

  def self.delta_messages_scope(conversation, after_message_id:)
    scope = eligible_messages_scope(conversation, include_private: false).without_history_imports
    return scope if after_message_id.blank?

    cursor = conversation.messages.select(:id, :created_at).find_by(id: after_message_id)
    arel = Message.arel_table
    return scope.where(arel[:id].gt(after_message_id)) if cursor.blank?

    scope.where(
      arel[:created_at].gt(cursor.created_at).or(
        arel[:created_at].eq(cursor.created_at).and(arel[:id].gt(cursor.id))
      )
    )
  end

  def self.build_entry(message, limit, time_zone)
    return if message.deleted

    text = text_for(message)
    return if text.blank?

    build_entry_from_text(message, text[0, limit], time_zone)
  end

  def self.build_entry_from_text(message, content, time_zone)
    {
      id: message.id,
      sender: sender_label(message),
      role: message.incoming? ? 'user' : 'assistant',
      private: message.private?,
      content: content,
      created_at: message.created_at.in_time_zone(time_zone).iso8601
    }
  end

  def self.sender_label(message)
    label = case message.sender_type
            when 'User' then 'Support Agent'
            when 'Contact' then 'User'
            else 'Bot'
            end
    message.private? ? "[Private Note] #{label}" : label
  end

  private_class_method :collect_entries, :audio_transcription_for, :audio_attachments_for, :attachment_transcription_text,
                       :ryze_transcription_text, :build_entry, :sender_label
end
