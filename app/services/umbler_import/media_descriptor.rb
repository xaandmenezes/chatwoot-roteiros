class UmblerImport::MediaDescriptor
  MESSAGE_TYPE_TO_FILE_TYPE = {
    'image' => :image,
    'sticker' => :image,
    'gif' => :image,
    'video' => :video,
    'audio' => :audio,
    'file' => :file,
    'document' => :file
  }.freeze

  def self.media_message?(raw_message)
    file = raw_message['file']
    return true if file.is_a?(Hash) && (file['url'].present? || file['failDownload'] == true || file['originalName'].present?)

    MESSAGE_TYPE_TO_FILE_TYPE.key?(raw_message['messageType'].to_s.downcase)
  end

  def self.extract(raw_message)
    file_hash = raw_message['file'].is_a?(Hash) ? raw_message['file'] : {}
    message_type = raw_message['messageType'].to_s.downcase
    content_type = normalize_content_type(file_hash['contentType'])
    {
      message_id: raw_message['id'].to_s,
      message_type: message_type,
      url: file_hash['url'].to_s.strip.presence,
      content_type: content_type,
      original_name: sanitize_filename(file_hash['originalName']),
      declared_size: parse_declared_size(file_hash['originalSizeBytes']),
      fail_download: file_hash['failDownload'] == true,
      transcription: file_hash['transcription'].to_s.strip.presence,
      file_type: resolve_file_type(message_type, content_type)
    }
  end

  def self.resolve_file_type(message_type, content_type)
    mapped = MESSAGE_TYPE_TO_FILE_TYPE[message_type]
    return mapped if mapped
    return :image if content_type.to_s.start_with?('image/')
    return :video if content_type.to_s.start_with?('video/')
    return :audio if content_type.to_s.start_with?('audio/')

    :file
  end

  def self.resolve_filename(metadata, fetched_filename, content_type)
    return metadata[:original_name] if metadata[:original_name].present?

    sanitized_fetched = sanitize_filename(fetched_filename)
    return sanitized_fetched if sanitized_fetched.present? && File.extname(sanitized_fetched).present?

    ext = Rack::Mime::MIME_TYPES.invert[content_type] || default_extension(metadata[:file_type], metadata[:message_type])
    "#{metadata[:file_type]}_#{metadata[:message_id].presence || 'media'}.#{ext.delete_prefix('.')}"
  end

  def self.build_attachment_meta(metadata)
    meta = {}
    meta['transcribed_text'] = metadata[:transcription] if metadata[:file_type] == :audio && metadata[:transcription].present?
    meta
  end

  def self.format_placeholder(metadata, reason, max_media_bytes:)
    name = metadata[:original_name].presence || metadata[:file_type].to_s
    details = []
    details << format_size(metadata[:declared_size]) if metadata[:declared_size]&.positive?
    details << metadata[:content_type] if metadata[:content_type].present?
    details_text = details.any? ? " (#{details.join(', ')})" : ''
    "[Anexo Umbler indisponível: #{name}#{details_text} — #{reason_label(reason, max_media_bytes)}]"
  end

  def self.normalize_content_type(value)
    value.to_s.split(';').first&.strip&.downcase.presence
  end

  def self.default_content_type(file_type, message_type)
    return 'image/webp' if message_type == 'sticker'

    { image: 'image/jpeg', video: 'video/mp4', audio: 'audio/ogg' }.fetch(file_type, 'application/octet-stream')
  end

  def self.default_extension(file_type, message_type)
    return 'webp' if message_type == 'sticker'

    { image: 'jpg', video: 'mp4', audio: 'ogg' }.fetch(file_type, 'bin')
  end

  def self.sanitize_filename(value)
    name = File.basename(value.to_s.strip.tr('\\', '/'))
    return if name.blank? || name == '.' || name == '..'

    name.gsub(/[\x00-\x1F\x7F]/, '')
  end

  def self.parse_declared_size(value)
    return value if value.is_a?(Integer) && value >= 0
    return if value.blank?

    size = Integer(value.to_s.strip, 10, exception: false)
    size if size && size >= 0
  end

  def self.reason_label(reason, max_media_bytes)
    case reason
    when :exceeds_size_limit then "excede o limite de #{format_size(max_media_bytes)}"
    when :media_skipped then 'mídia ignorada por configuração (SKIP_MEDIA)'
    when :source_download_failed then 'falha de download registrada no Umbler'
    when :unsafe_url, :invalid_url then 'URL de mídia bloqueada ou inválida'
    when :empty_file then 'arquivo vazio'
    when :missing_url then 'URL de mídia ausente'
    else 'erro ao baixar mídia'
    end
  end

  def self.format_size(bytes)
    return "#{bytes} B" if bytes < 1.kilobyte
    return "#{(bytes / 1.kilobyte.to_f).round(1)} KB" if bytes < 1.megabyte

    "#{(bytes / 1.megabyte.to_f).round(1)} MB"
  end
end
