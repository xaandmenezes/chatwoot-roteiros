class Attachments::PdfBlobBackfill
  PDF_CONTENT_TYPE = Attachments::PdfBlobDeduplicator::PDF_CONTENT_TYPE

  def initialize(account:, dry_run: true, limit: nil, service_name: Attachments::PdfBlobDeduplicator.default_service_name)
    @account = account
    @dry_run = dry_run
    @limit = limit
    @service_name = service_name.to_s
  end

  def perform
    stats = {
      dry_run: @dry_run,
      groups: 0,
      repointed_attachments: 0,
      purged_blobs: 0,
      reclaimed_bytes: 0,
      skipped_groups: 0
    }
    processed = 0

    duplicate_groups.each do |checksum, byte_size, filename|
      break if limit_reached?(processed)

      processed = process_group(checksum, byte_size, filename, stats, processed)
    end

    stats
  end

  private

  def limit_reached?(processed)
    @limit.present? && processed >= @limit
  end

  def eligible_attachments_scope
    Attachment
      .joins(:message, file_attachment: :blob)
      .where(account_id: @account.id, messages: { message_type: :outgoing, private: false })
      .where(active_storage_blobs: { content_type: PDF_CONTENT_TYPE, service_name: @service_name })
      .where(ActiveStorage::Blob.arel_table[:byte_size].gt(0))
      .where.not(active_storage_blobs: { checksum: nil })
  end

  def duplicate_groups
    blobs = ActiveStorage::Blob.arel_table
    eligible_attachments_scope
      .group(blobs[:checksum], blobs[:byte_size], blobs[:filename])
      .having(blobs[:id].count(true).gt(1))
      .order(blobs[:byte_size].desc)
      .pluck(blobs[:checksum], blobs[:byte_size], blobs[:filename])
  end

  def group_blobs(checksum, byte_size, filename)
    blob_ids = eligible_attachments_scope
               .where(active_storage_blobs: { checksum: checksum, byte_size: byte_size, filename: filename })
               .select(ActiveStorage::Blob.arel_table[:id])
    ActiveStorage::Blob.where(id: blob_ids).order(:id).to_a
  end

  def process_group(checksum, byte_size, filename, stats, processed)
    blobs = group_blobs(checksum, byte_size, filename)
    canonical = blobs.find { |blob| !blob.composed && blob.service.exist?(blob.key) }
    unless canonical
      stats[:skipped_groups] += 1
      return processed
    end

    group_counted, processed = process_duplicates(canonical, blobs, stats, processed)
    stats[:groups] += 1 if group_counted
    processed
  end

  def process_duplicates(canonical, blobs, stats, processed)
    group_counted = false
    blobs.each do |duplicate_blob|
      next if duplicate_blob.id == canonical.id
      break if limit_reached?(processed)

      applied = process_duplicate_blob(canonical, duplicate_blob, stats)
      next if applied == :skipped

      break if applied == :aborted

      group_counted = true
      processed += 1
    end
    [group_counted, processed]
  end

  def process_duplicate_blob(canonical, duplicate_blob, stats)
    eligible_ids = eligible_active_storage_attachment_ids(duplicate_blob.id)
    return :skipped if eligible_ids.empty?
    return :aborted unless @dry_run || canonical_available?(canonical, stats)

    apply_duplicate(canonical, duplicate_blob, eligible_ids, stats)
    :applied
  end

  def canonical_available?(canonical, stats)
    return true if canonical.service.exist?(canonical.key)

    stats[:skipped_groups] += 1
    false
  end

  def eligible_active_storage_attachment_ids(blob_id)
    eligible_record_ids = Attachment
                          .joins(:message)
                          .where(account_id: @account.id, messages: { message_type: :outgoing, private: false })
                          .select(:id)

    ActiveStorage::Attachment.where(
      record_type: 'Attachment',
      name: 'file',
      record_id: eligible_record_ids,
      blob_id: blob_id
    ).pluck(:id)
  end

  def apply_duplicate(canonical, duplicate_blob, eligible_ids, stats)
    if @dry_run
      stats[:repointed_attachments] += eligible_ids.size
      unless ActiveStorage::Attachment.where(blob_id: duplicate_blob.id).where.not(id: eligible_ids).exists?
        stats[:purged_blobs] += 1
        stats[:reclaimed_bytes] += duplicate_blob.byte_size
      end
      return
    end

    repoint_and_purge(canonical, duplicate_blob, eligible_ids, stats)
  end

  def repoint_and_purge(canonical, duplicate_blob, eligible_ids, stats)
    ActiveRecord::Base.transaction do
      ActiveStorage::Attachment.where(id: eligible_ids).find_each do |attachment|
        attachment.update!(blob_id: canonical.id)
      end
    end
    stats[:repointed_attachments] += eligible_ids.size

    return unless ActiveStorage::Attachment.where(blob_id: duplicate_blob.id).none?

    duplicate_blob.purge
    return unless duplicate_blob.destroyed?

    stats[:purged_blobs] += 1
    stats[:reclaimed_bytes] += duplicate_blob.byte_size
  end
end
