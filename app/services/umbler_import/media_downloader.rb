class UmblerImport::MediaDownloader
  DEFAULT_MAX_MEDIA_BYTES = 15.megabytes
  DEFAULT_OPEN_TIMEOUT = 5
  DEFAULT_READ_TIMEOUT = 20
  RETRY_AUTH_CODES = %w[401 403].freeze
  TRUSTED_BEARER_DOMAIN = 'umbler.com'.freeze

  DownloadResult = Struct.new(
    :status,
    :blob,
    :file_type,
    :filename,
    :content_type,
    :byte_size,
    :extension,
    :meta,
    :reason,
    :placeholder,
    keyword_init: true
  ) do
    def downloaded?
      status == :downloaded
    end

    def fallback?
      status == :fallback
    end
  end

  def initialize(token: nil, max_media_bytes: DEFAULT_MAX_MEDIA_BYTES, dry_run: true, skip_media: false, timeouts: {})
    @token = token.to_s.strip.presence
    @max_media_bytes = max_media_bytes
    @dry_run = dry_run
    @skip_media = skip_media
    @open_timeout = timeouts.fetch(:open, DEFAULT_OPEN_TIMEOUT)
    @read_timeout = timeouts.fetch(:read, DEFAULT_READ_TIMEOUT)
  end

  def fetch(raw_message)
    return unless UmblerImport::MediaDescriptor.media_message?(raw_message)

    metadata = UmblerImport::MediaDescriptor.extract(raw_message)
    return build_fallback(metadata, :media_skipped) if @skip_media

    early_result = check_preconditions(metadata)
    return early_result if early_result
    return dry_run_result(metadata) if @dry_run

    download_and_store(metadata)
  end

  private

  def check_preconditions(metadata)
    return build_fallback(metadata, :source_download_failed) if metadata[:fail_download]
    return build_fallback(metadata, :missing_url) if metadata[:url].blank?
    return build_fallback(metadata, :invalid_url) unless valid_http_url?(metadata[:url])
    return build_fallback(metadata, :exceeds_size_limit) if metadata[:declared_size] && metadata[:declared_size] > @max_media_bytes

    nil
  end

  def dry_run_result(metadata)
    descriptor = UmblerImport::MediaDescriptor
    content_type = metadata[:content_type] || descriptor.default_content_type(metadata[:file_type], metadata[:message_type])
    DownloadResult.new(
      status: :dry_run_downloadable,
      file_type: metadata[:file_type],
      filename: descriptor.resolve_filename(metadata, nil, content_type),
      content_type: content_type,
      byte_size: metadata[:declared_size],
      meta: descriptor.build_attachment_meta(metadata)
    )
  end

  def download_and_store(metadata)
    fetch_with_optional_auth(metadata[:url]) do |result|
      return build_fallback(metadata, :empty_file) unless result.tempfile.size.positive?

      store_blob(metadata, result)
    end
  rescue SafeFetch::FileTooLargeError
    build_fallback(metadata, :exceeds_size_limit)
  rescue SafeFetch::InvalidUrlError, SafeFetch::UnsafeUrlError => e
    Rails.logger.warn("Umbler import blocked unsafe media URL for #{metadata[:message_id]}: #{e.class}")
    build_fallback(metadata, :unsafe_url)
  rescue SafeFetch::Error, ActiveStorage::Error, IOError, SystemCallError => e
    Rails.logger.warn("Umbler import media download failed for #{metadata[:message_id]}: #{e.class}")
    build_fallback(metadata, :download_failed)
  end

  def fetch_with_optional_auth(url, &)
    safe_get(url, headers: nil, &)
  rescue SafeFetch::HttpError => e
    raise unless retry_with_bearer?(url, e)

    safe_get(url, headers: { 'Authorization' => "Bearer #{@token}" }, &)
  end

  def safe_get(url, headers:, &)
    SafeFetch.fetch(
      url,
      headers: headers,
      max_bytes: @max_media_bytes,
      validate_content_type: false,
      open_timeout: @open_timeout,
      read_timeout: @read_timeout,
      &
    )
  end

  def retry_with_bearer?(url, error)
    return false if @token.blank?

    code = error.message.to_s.split.first
    return false unless RETRY_AUTH_CODES.include?(code)

    trusted_bearer_url?(url)
  end

  def trusted_bearer_url?(url)
    uri = URI.parse(url)
    return false unless uri.is_a?(URI::HTTPS) && uri.port == 443 && uri.userinfo.nil?

    host = uri.host.to_s.downcase
    host == TRUSTED_BEARER_DOMAIN || host.end_with?(".#{TRUSTED_BEARER_DOMAIN}")
  rescue URI::InvalidURIError
    false
  end

  def store_blob(metadata, fetch_result)
    descriptor = UmblerImport::MediaDescriptor
    content_type = resolve_downloaded_content_type(metadata, fetch_result)
    file_type = descriptor.resolve_file_type(metadata[:message_type], content_type)
    filename = descriptor.resolve_filename(metadata, fetch_result.filename, content_type)
    blob = ActiveStorage::Blob.create_and_upload!(
      io: fetch_result.tempfile, filename: filename, content_type: content_type, identify: false
    )

    DownloadResult.new(
      status: :downloaded, blob: blob, file_type: file_type, filename: filename, content_type: content_type,
      byte_size: fetch_result.tempfile.size, extension: File.extname(filename).delete_prefix('.').presence,
      meta: descriptor.build_attachment_meta(metadata)
    )
  end

  def resolve_downloaded_content_type(metadata, fetch_result)
    descriptor = UmblerImport::MediaDescriptor
    metadata[:content_type] || descriptor.normalize_content_type(fetch_result.content_type) ||
      descriptor.default_content_type(metadata[:file_type], metadata[:message_type])
  end

  def build_fallback(metadata, reason)
    descriptor = UmblerImport::MediaDescriptor
    DownloadResult.new(
      status: :fallback,
      file_type: metadata[:file_type],
      filename: metadata[:original_name],
      content_type: metadata[:content_type],
      byte_size: metadata[:declared_size],
      meta: descriptor.build_attachment_meta(metadata),
      reason: reason,
      placeholder: descriptor.format_placeholder(metadata, reason, max_media_bytes: @max_media_bytes)
    )
  end

  def valid_http_url?(url)
    uri = URI.parse(url)
    (uri.is_a?(URI::HTTP) || uri.is_a?(URI::HTTPS)) && uri.host.present?
  rescue URI::InvalidURIError
    false
  end
end
