class UmblerImport::MessagePreparer
  BLOB_SLICE_SIZE = 500

  def initialize(account:, inbox:, batch_id:, token:, options: {})
    @account = account
    @inbox = inbox
    @batch_id = batch_id
    @token = token
    @max_media_bytes = options.fetch(:max_media_bytes, UmblerImport::MediaDownloader::DEFAULT_MAX_MEDIA_BYTES)
    @dry_run = options.fetch(:dry_run, true)
    @skip_media = options.fetch(:skip_media, false)
    @disk_guard = options[:disk_guard]
  end

  def prepare(selection:, fallback_time:, existing_source_ids:)
    downloader = UmblerImport::MediaDownloader.new(
      token: @token, max_media_bytes: @max_media_bytes, dry_run: @dry_run, skip_media: @skip_media
    )
    mapper = UmblerImport::MessageMapper.new(
      account: @account, inbox: @inbox, batch_id: @batch_id,
      fallback_time: fallback_time, chat_id: selection.chat.fetch('id')
    )
    uploaded_blobs = []
    mapped = selection.messages.map do |raw_message|
      map_message(raw_message, downloader, mapper, existing_source_ids, uploaded_blobs)
    end
    [mapped, uploaded_blobs]
  rescue StandardError
    self.class.purge_unattached_blobs(uploaded_blobs)
    raise
  end

  def self.attached_blob_ids(blobs)
    blob_ids = Array(blobs).compact.map(&:id).uniq
    return Set.new if blob_ids.empty?

    attached = Set.new
    blob_ids.each_slice(BLOB_SLICE_SIZE) do |slice|
      attached.merge(ActiveStorage::Attachment.where(blob_id: slice).distinct.pluck(:blob_id))
    end
    attached
  end

  def self.attached_media_stats(blobs)
    unique_blobs = Array(blobs).compact.uniq(&:id)
    attached = attached_blob_ids(unique_blobs)
    kept = unique_blobs.select { |blob| attached.include?(blob.id) }
    { count: kept.size, bytes: kept.sum { |blob| blob.byte_size.to_i } }
  end

  def self.purge_unattached_blobs(blobs)
    unique_blobs = Array(blobs).compact.uniq(&:id)
    return if unique_blobs.empty?

    attached = attached_blob_ids(unique_blobs)
    unique_blobs.each do |blob|
      next if attached.include?(blob.id)

      purge_single_blob(blob)
    end
  end

  def self.purge_single_blob(blob)
    blob.purge
  rescue StandardError => e
    Rails.logger.warn("Umbler import could not purge orphan blob #{blob.id}: #{e.class}")
  end
  private_class_method :purge_single_blob

  private

  def map_message(raw_message, downloader, mapper, existing_source_ids, uploaded_blobs)
    source_id = "umbler:#{raw_message['id'].to_s.strip}"
    media_result = fetch_media(raw_message, downloader, existing_source_ids.include?(source_id))
    uploaded_blobs << media_result.blob if media_result&.downloaded?
    mapper.map(raw_message, media_result: media_result)
  end

  def fetch_media(raw_message, downloader, already_exists)
    return if already_exists

    check_disk_before_media! if UmblerImport::MediaDescriptor.media_message?(raw_message)
    downloader.fetch(raw_message)
  end

  def check_disk_before_media!
    return unless @disk_guard && !@dry_run && !@skip_media

    @disk_guard.check!
  end
end
