require 'time'

class UmblerImport::MessageMapper
  MAX_CONTENT_LENGTH = 150_000

  MappedMessage = Struct.new(
    :umbler_id,
    :source_id,
    :direction,
    :message_type_name,
    :in_reply_to_umbler_id,
    :attributes,
    :attachment_attributes,
    :blob,
    :media_result,
    keyword_init: true
  )

  def initialize(account:, inbox:, batch_id:, fallback_time:, chat_id: nil)
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @fallback_time = fallback_time
    @chat_id = chat_id.to_s.strip.presence
  end

  def map(raw_message, media_result: nil)
    umbler_id = raw_message['id'].to_s.strip
    raise ArgumentError, 'Umbler message is missing id' if umbler_id.blank?

    context = build_context(raw_message, umbler_id, media_result)
    MappedMessage.new(
      umbler_id: umbler_id,
      source_id: "umbler:#{umbler_id}",
      direction: context[:direction],
      message_type_name: raw_message['messageType'].to_s.presence || 'Text',
      in_reply_to_umbler_id: context[:reply_id],
      attributes: build_message_attributes(raw_message, context),
      attachment_attributes: build_attachment_attributes(media_result, context[:timestamps][:created_at]),
      blob: media_result&.downloaded? ? media_result.blob : nil,
      media_result: media_result
    )
  end

  private

  def build_context(raw_message, umbler_id, media_result)
    {
      umbler_id: umbler_id,
      timestamps: extract_timestamps(raw_message),
      direction: resolve_direction(raw_message),
      reply_id: extract_reply_id(raw_message),
      content: build_content(raw_message, media_result)&.truncate(MAX_CONTENT_LENGTH),
      media_result: media_result
    }
  end

  def resolve_direction(raw_message)
    return :private_note if raw_message['isPrivate'] == true
    return :incoming if raw_message['source'].to_s == 'Contact'

    :outgoing
  end

  def build_message_attributes(raw_message, context)
    direction = context[:direction]
    timestamps = context[:timestamps]
    {
      account_id: @account.id, inbox_id: @inbox.id, conversation_id: nil,
      message_type: chatwoot_message_type(direction),
      content_type: chatwoot_content_type(raw_message, context[:media_result]),
      content: context[:content], processed_message_content: context[:content],
      private: direction == :private_note, status: chatwoot_status(direction),
      sender_type: direction == :incoming ? 'Contact' : nil, sender_id: nil,
      source_id: "umbler:#{context[:umbler_id]}",
      external_source_ids: { 'umbler' => context[:umbler_id] },
      content_attributes: build_content_attributes(raw_message, direction, timestamps[:created_at], context[:reply_id]),
      additional_attributes: build_additional_attributes(raw_message, context),
      created_at: timestamps[:created_at], updated_at: timestamps[:updated_at]
    }
  end

  def chatwoot_message_type(direction)
    direction == :incoming ? Message.message_types['incoming'] : Message.message_types['outgoing']
  end

  def chatwoot_status(direction)
    direction == :outgoing ? Message.statuses['delivered'] : Message.statuses['sent']
  end

  def chatwoot_content_type(raw_message, media_result)
    return Message.content_types['sticker'] if raw_message['messageType'].to_s.casecmp('sticker').zero? && media_result&.downloaded?

    Message.content_types['text']
  end

  def build_content_attributes(raw_message, direction, created_at, reply_id)
    attrs = { 'external_created_at' => created_at.to_i }
    attrs['external_echo'] = true if direction == :outgoing
    attrs['in_reply_to_external_id'] = "umbler:#{reply_id}" if reply_id.present?
    attrs['edited'] = true if edited_content(raw_message).present?
    attrs
  end

  def build_additional_attributes(raw_message, context)
    attrs = {
      'ryze_historical_sync' => true,
      'umbler_historical_import' => true,
      'umbler_import_batch_id' => @batch_id,
      'umbler_chat_id' => @chat_id,
      'umbler_message_id' => context[:umbler_id],
      'umbler_source' => raw_message['source'].to_s.presence,
      'umbler_message_type' => raw_message['messageType'].to_s.presence
    }.compact
    attrs['umbler_in_reply_to_id'] = context[:reply_id] if context[:reply_id].present?
    attrs['umbler_media_fallback_reason'] = context[:media_result].reason.to_s if context[:media_result]&.fallback?
    attrs
  end

  def build_content(raw_message, media_result)
    base_text = extract_base_text(raw_message)
    if media_result&.fallback?
      parts = [base_text, media_result.placeholder, fallback_transcription(raw_message)].compact_blank
      return parts.join("\n\n")
    end

    return base_text if base_text.present? || media_result&.downloaded? || media_result&.status == :dry_run_downloadable

    non_text_placeholder(raw_message)
  end

  def extract_base_text(raw_message)
    edited = edited_content(raw_message)
    return edited if edited.present?

    caption = raw_message['file'].is_a?(Hash) ? raw_message.dig('file', 'caption').to_s.presence : nil
    caption || raw_message['content'].to_s.presence
  end

  def edited_content(raw_message)
    edit = raw_message['latestEdit']
    return unless edit.is_a?(Hash)

    edit['content'].to_s.presence
  end

  def fallback_transcription(raw_message)
    transcription = raw_message['file'].is_a?(Hash) ? raw_message.dig('file', 'transcription').to_s.strip.presence : nil
    "Transcrição Umbler: #{transcription}" if transcription
  end

  def non_text_placeholder(raw_message)
    case raw_message['messageType'].to_s.downcase
    when 'location' then format_location_placeholder(raw_message['location'])
    when 'contact' then '[Contato compartilhado]'
    else "[Mensagem Umbler sem texto (#{raw_message['messageType'].presence || 'unknown'})]"
    end
  end

  def format_location_placeholder(location)
    return '[Localização compartilhada]' unless location.is_a?(Hash)

    details = [location['name'], location['address']].compact_blank
    coords = [location['latitude'], location['longitude']].compact_blank
    details << coords.join(', ') if coords.size == 2
    details.any? ? "[Localização compartilhada: #{details.join(' — ')}]" : '[Localização compartilhada]'
  end

  def build_attachment_attributes(media_result, created_at)
    return unless media_result&.downloaded?

    {
      account_id: @account.id,
      file_type: Attachment.file_types.fetch(media_result.file_type.to_s),
      extension: media_result.extension,
      meta: media_result.meta || {},
      created_at: created_at,
      updated_at: created_at
    }
  end

  def extract_timestamps(raw_message)
    created_at = parse_time(raw_message['eventAtUTC']) || parse_time(raw_message['createdAtUTC']) || @fallback_time
    edit = raw_message['latestEdit']
    edited_at = parse_edit_time(edit) if edit.is_a?(Hash)
    { created_at: created_at, updated_at: edited_at || created_at }
  end

  def parse_edit_time(edit)
    parse_time(edit['senderAtUTC']) || parse_time(edit['eventAtUTC']) || parse_time(edit['createdAtUTC'])
  end

  def extract_reply_id(raw_message)
    reply = raw_message['inReplyTo']
    return reply['id'].to_s.strip.presence if reply.is_a?(Hash)

    reply.to_s.strip.presence
  end

  def parse_time(value)
    return value.utc if value.is_a?(Time)
    return if value.blank?

    Time.iso8601(value.to_s).utc
  rescue ArgumentError
    nil
  end
end
