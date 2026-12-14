class UmblerImport::BulkReporter
  def initialize(output: $stdout)
    @output = output
  end

  def log_channel_start(channel:, channel_state:, dry_run:)
    mode = dry_run ? 'DRY RUN' : 'APPLIED'
    write_line(
      "[#{mode}] Umbler bulk channel start: channel=#{channel['name']} (#{channel['id']}) " \
      "start_skip=#{channel_state['next_skip']}"
    )
  end

  def log_progress(channel:, channel_state:, stats:, free_disk_gb:)
    total = channel_state['total_reported'] || '?'
    media_mb = bytes_to_mb(stats['media_bytes'])
    write_line(
      "[Umbler bulk] channel=#{channel['name']} (#{channel_state['processed_in_channel']}/#{total}) " \
      "created=#{stats['chats_created']} merged=#{stats['chats_merged']} skipped=#{skipped_count(stats)} " \
      "failed=#{stats['chats_failed']} msgs=#{stats['messages_imported']}/#{stats['messages_deduped']}dup " \
      "media=#{stats['media_downloaded']} (#{media_mb} MB) free_disk_gb=#{free_disk_gb || 'n/a'}"
    )
  end

  def log_pause(reason:, detail:)
    write_line("[Umbler bulk] PAUSED (#{reason}): #{detail}")
  end

  def self.format_summary_lines(result, account:, inbox:)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    stats = result.stats
    [
      "[#{mode}] Umbler bulk import summary:",
      "  status=#{result.status} batch_id=#{result.batch_id} account_id=#{account.id} inbox_id=#{inbox.id} (#{inbox.name})",
      "  window: mode=#{result.filter_mode} since=#{result.since_at&.iso8601} until=#{result.until_at&.iso8601}",
      "  channels=#{result.channels.map { |ch| "#{ch['name']}(#{ch['id']})" }.join(', ')}",
      format_chats_line(stats),
      format_messages_line(stats),
      format_media_and_disk_line(result, stats),
      "  state_file=#{result.state_file} failures_recorded=#{result.failures.size}"
    ]
  end

  class << self
    private

    def format_chats_line(stats)
      "  chats: seen=#{stats['chats_seen']} created=#{stats['chats_created']} merged=#{stats['chats_merged']} " \
        "already_imported=#{stats['chats_skipped_already_imported']} ryze_overlap=#{stats['chats_skipped_ryze_overlap']} " \
        "groups=#{stats['chats_skipped_group']} empty=#{stats['chats_skipped_empty']} " \
        "invalid_phone=#{stats['chats_skipped_invalid_phone']} out_of_window=#{stats['chats_skipped_out_of_window']} " \
        "failed=#{stats['chats_failed']}"
    end

    def format_messages_line(stats)
      "  messages: total=#{stats['messages_total']} imported=#{stats['messages_imported']} " \
        "deduped=#{stats['messages_deduped']} skipped_ryze_overlap=#{stats['messages_skipped_ryze_overlap']}"
    end

    def format_media_and_disk_line(result, stats)
      media_mb = (stats['media_bytes'].to_f / 1.megabyte).round(2)
      "  media: total=#{stats['media_total']} downloaded=#{stats['media_downloaded']} " \
        "fallback=#{stats['media_fallback']} size_mb=#{media_mb} free_disk_gb=#{result.free_disk_gb || 'n/a'}"
    end
  end

  private

  def skipped_count(stats)
    %w[
      chats_skipped_group chats_skipped_invalid_phone chats_skipped_empty
      chats_skipped_out_of_window chats_skipped_ryze_overlap chats_skipped_already_imported
    ].sum { |key| stats[key].to_i }
  end

  def bytes_to_mb(bytes)
    (bytes.to_f / 1.megabyte).round(2)
  end

  def write_line(text)
    @output&.puts(text)
  end
end
