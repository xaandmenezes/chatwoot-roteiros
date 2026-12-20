require 'json'

class Psr::AttributionBackfill::Rollbacker
  Result = Struct.new(
    :dry_run, :account_id, :snapshot_path, :entries_count, :would_restore, :would_delete,
    :restored, :deleted, :skipped, :errors,
    keyword_init: true
  )

  SNAPSHOT_COLUMNS = Psr::AttributionBackfill::SnapshotStore::SNAPSHOT_COLUMNS

  def initialize(account:, snapshot_path:, dry_run: true)
    @account = account
    @snapshot_path = snapshot_path.to_s.strip
    @dry_run = Psr::AttributionBackfill::Config.parse_boolean!(dry_run, 'dry_run')
  end

  def perform
    validate_inputs!
    entries = load_earliest_entries
    stats = initial_stats(entries.size)
    entries.each_value { |entry| process_entry(entry, stats) }
    Result.new(dry_run: @dry_run, account_id: @account.id, snapshot_path: @snapshot_path, **stats)
  end

  def self.format_lines(result)
    mode = result.dry_run ? 'DRY RUN' : 'ROLLED BACK'
    [
      "[#{mode}] psr:rollback_attributions account_id=#{result.account_id} snapshot_path=#{result.snapshot_path}",
      "  entries=#{result.entries_count} would_restore=#{result.would_restore} would_delete=#{result.would_delete} " \
      "restored=#{result.restored} deleted=#{result.deleted} skipped=#{result.skipped} errors=#{result.errors}"
    ]
  end

  private

  def validate_inputs!
    raise ArgumentError, 'account is required' unless @account.is_a?(Account)
    raise ArgumentError, 'snapshot_path is required' if @snapshot_path.blank?
    raise ArgumentError, "Snapshot file not found: #{@snapshot_path}" unless File.file?(@snapshot_path)
  end

  def load_earliest_entries
    entries = {}
    File.foreach(@snapshot_path).with_index(1) do |line, line_no|
      next if line.strip.blank?

      entry = parse_line(line, line_no)
      validate_entry!(entry, line_no)
      entries[entry['conversation_id']] ||= entry
    end
    entries
  end

  def parse_line(line, line_no)
    JSON.parse(line)
  rescue JSON::ParserError => e
    raise ArgumentError, "Invalid JSON in snapshot line #{line_no}: #{e.message}"
  end

  def validate_entry!(entry, line_no)
    raise ArgumentError, "Snapshot line #{line_no} is not a JSON object" unless entry.is_a?(Hash)
    return if entry['account_id'].to_i == @account.id

    raise ArgumentError, "Snapshot line #{line_no} belongs to account_id=#{entry['account_id']}, expected #{@account.id}"
  end

  def initial_stats(entry_count)
    { entries_count: entry_count, would_restore: 0, would_delete: 0, restored: 0, deleted: 0, skipped: 0, errors: 0 }
  end

  def process_entry(entry, stats)
    conversation = @account.conversations.find_by(id: entry['conversation_id'])
    if conversation.nil?
      stats[:skipped] += 1
      return
    end

    if entry['action'] == 'created'
      rollback_created(conversation, stats)
    else
      rollback_updated(conversation, entry['snapshot'], stats)
    end
  rescue StandardError => e
    stats[:errors] += 1
    Rails.logger.warn("PSR attribution rollback failed for conversation=#{entry['conversation_id']} (#{e.class}: #{e.message})")
  end

  def rollback_created(conversation, stats)
    existing = conversation.psr_conversation_attribution
    if existing.nil?
      stats[:skipped] += 1
      return
    end

    if @dry_run
      stats[:would_delete] += 1
      return
    end

    conversation.with_lock { conversation.reload_psr_conversation_attribution&.destroy! }
    stats[:deleted] += 1
  end

  def rollback_updated(conversation, snapshot, stats)
    if !snapshot.is_a?(Hash) || snapshot.empty?
      stats[:skipped] += 1
      return
    end

    if @dry_run
      stats[:would_restore] += 1
      return
    end

    restore_attributes!(conversation, snapshot.slice(*SNAPSHOT_COLUMNS))
    stats[:restored] += 1
  end

  def restore_attributes!(conversation, attrs)
    conversation.with_lock do
      record = conversation.reload_psr_conversation_attribution
      if record
        record.update!(attrs)
      else
        conversation.create_psr_conversation_attribution!(attrs.merge('account_id' => @account.id, 'contact_id' => conversation.contact_id))
      end
    end
  end
end
