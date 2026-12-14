class UmblerImport::BulkImporter
  ALLOWED_OPTIONS = UmblerImport::BulkConfig::ALLOWED_OPTIONS
  DEFAULT_REQUEST_INTERVAL_MS = UmblerImport::BulkConfig::DEFAULT_REQUEST_INTERVAL_MS
  DEFAULT_PAGE_SIZE = UmblerImport::BulkConfig::DEFAULT_PAGE_SIZE
  DEFAULT_MAX_CONSECUTIVE_ERRORS = UmblerImport::BulkConfig::DEFAULT_MAX_CONSECUTIVE_ERRORS
  DEFAULT_PROGRESS_EVERY = UmblerImport::BulkConfig::DEFAULT_PROGRESS_EVERY

  Result = Struct.new(
    :status, :dry_run, :batch_id, :state_file, :organization_id, :filter_mode,
    :since_at, :until_at, :channels, :stats, :failures, :free_disk_gb, :paused_reason,
    keyword_init: true
  )

  def initialize(account:, inbox:, client: nil, **options)
    @account = account
    @inbox = inbox
    @config = UmblerImport::BulkConfig.build(options)
    @client = client || build_client(options)
    @disk_guard = options[:disk_guard] || UmblerImport::DiskGuard.new(min_free_gb: @config[:min_free_disk_gb])
    @state_store = UmblerImport::StateStore.new(batch_id: @config[:batch_id], state_file: @config[:state_file])
    @reporter = UmblerImport::BulkReporter.new(output: options.fetch(:output, $stdout))
  end

  def perform
    UmblerImport::BulkConfig.validate!(account: @account, inbox: @inbox, config: @config)
    channels = resolve_channels!
    @state = @state_store.load_or_initialize(
      metadata: UmblerImport::BulkConfig.state_metadata(account: @account, inbox: @inbox, config: @config),
      channels: channels,
      explicit_checks: UmblerImport::BulkConfig.explicit_resume_checks(@config)
    )
    UmblerImport::BulkConfig.sync_from_state!(@config, @state)
    @processor = UmblerImport::BulkChatProcessor.new(
      account: @account, inbox: @inbox, client: @client, config: @config, disk_guard: @disk_guard
    )
    @run = { inspected: 0, consecutive_errors: 0, streak_start_skip: nil, status: 'completed', paused_reason: nil }

    process_channels!(channels)
    finalize_state!
    build_result(channels)
  end

  private

  def build_client(options)
    UmblerImport::Client.new(
      token: @config[:token], organization_id: @config[:organization_id],
      request_interval_ms: @config[:request_interval_ms], transport_options: { sleeper: options[:sleeper] }
    )
  end

  def resolve_channels!
    all_channels = @client.channels
    UmblerImport::ChannelMatcher.validate_overlap_ids!(all_channels, @config[:ryze_overlap_channel_ids])
    UmblerImport::ChannelMatcher.resolve_bulk!(
      all_channels, channel_ids: @config[:channel_ids], channel_names: @config[:channel_names]
    )
  end

  def process_channels!(channels)
    channels.each do |channel|
      channel_state = @state['channels'].fetch(channel.fetch('id'))
      next if channel_state['status'] == 'completed'

      process_channel!(channel, channel_state)
      break unless @run[:status] == 'completed'
    end
  end

  def process_channel!(channel, channel_state)
    @run[:consecutive_errors] = 0
    @run[:streak_start_skip] = nil
    channel_state['status'] = 'in_progress'
    @state['current_channel_id'] = channel.fetch('id')
    @reporter.log_channel_start(channel: channel, channel_state: channel_state, dry_run: @config[:dry_run])
    effective_take = @config[:page_size]

    loop do
      page = fetch_channel_page(channel, channel_state, effective_take)
      break unless page

      effective_take = clamp_page_take(effective_take, page[:max_take])
      channel_state['total_reported'] = page[:total]
      return mark_channel_completed!(channel_state) if page[:items].empty?
      return if process_page_items!(channel, channel_state, page[:items])
      return mark_channel_completed!(channel_state) if channel_state['next_skip'] >= page[:total]
    end
  end

  def fetch_channel_page(channel, channel_state, take)
    @client.list_chats_page(
      channel_id: channel.fetch('id'), skip: channel_state['next_skip'], take: take,
      filter_mode: @config[:filter_mode], window: { since_at: @config[:since_at], until_at: @config[:until_at] }
    )
  rescue UmblerImport::Client::Error => e
    @state_store.record_failure(@state, channel_id: channel.fetch('id'), chat_id: nil, error: e)
    pause_run!(status: 'aborted_api_error', reason: 'api_error', detail: e.message)
    nil
  end

  def process_page_items!(channel, channel_state, items)
    page_start_skip = channel_state['next_skip']
    items.each_with_index do |summary, idx|
      return true if pause_for_low_disk?

      process_single_item!(channel, channel_state, summary, page_start_skip + idx)
      return true unless @run[:status] == 'completed'
      return mark_limit_reached! if @config[:limit] && @run[:inspected] >= @config[:limit]
    end
    false
  end

  def process_single_item!(channel, channel_state, summary, item_skip)
    outcome = @processor.process(summary: summary, channel: channel)
    @run[:inspected] += 1
    @state['stats']['chats_seen'] += 1
    record_chat_success!(channel, channel_state, summary, item_skip, outcome)
  rescue UmblerImport::DiskGuard::LowDiskSpaceError => e
    pause_run!(status: 'paused_low_disk', reason: 'low_disk_space', detail: e.message)
  rescue StandardError => e
    @run[:inspected] += 1
    @state['stats']['chats_seen'] += 1
    handle_chat_failure!(channel, channel_state, summary, item_skip, e)
  end

  def record_chat_success!(channel, channel_state, summary, item_skip, outcome)
    @run[:consecutive_errors] = 0
    @run[:streak_start_skip] = nil
    @state_store.apply_outcome!(@state, outcome)
    @state_store.advance_channel_cursor!(channel_state, item_skip + 1, summary['id'])
    persist_checkpoint!
    maybe_log_progress(channel, channel_state)
  end

  def handle_chat_failure!(channel, channel_state, summary, item_skip, error)
    @run[:streak_start_skip] ||= item_skip
    @run[:consecutive_errors] += 1
    @state['stats']['chats_failed'] += 1
    @state_store.record_failure(@state, channel_id: channel.fetch('id'), chat_id: summary['id'], error: error)

    if @run[:consecutive_errors] >= @config[:max_consecutive_errors]
      channel_state['next_skip'] = @run[:streak_start_skip]
      detail = "Reached #{@config[:max_consecutive_errors]} consecutive errors (last: #{error.class})"
      pause_run!(status: 'aborted_consecutive_errors', reason: 'consecutive_errors', detail: detail)
    else
      @state_store.advance_channel_cursor!(channel_state, item_skip + 1, summary['id'])
      persist_checkpoint!
    end
  end

  def pause_for_low_disk?
    return false if @config[:dry_run]

    @disk_guard.check!
    false
  rescue UmblerImport::DiskGuard::LowDiskSpaceError => e
    pause_run!(status: 'paused_low_disk', reason: 'low_disk_space', detail: e.message)
    true
  end

  def pause_run!(status:, reason:, detail:)
    @run[:status] = status
    @run[:paused_reason] = detail
    @reporter.log_pause(reason: reason, detail: detail)
    persist_checkpoint!
  end

  def mark_limit_reached!
    @run[:status] = 'limit_reached'
    @run[:paused_reason] = "Reached LIMIT=#{@config[:limit]}"
    true
  end

  def mark_channel_completed!(channel_state)
    channel_state['status'] = 'completed'
    persist_checkpoint!
  end

  def maybe_log_progress(channel, channel_state)
    return unless (@run[:inspected] % @config[:progress_every]).zero?

    @reporter.log_progress(channel: channel, channel_state: channel_state, stats: @state['stats'], free_disk_gb: @disk_guard.free_gb)
  end

  def finalize_state!
    @state['status'] = @run[:status]
    persist_checkpoint!
  end

  def persist_checkpoint!
    @state_store.save!(@state) unless @config[:dry_run]
  end

  def build_result(channels)
    Result.new(
      status: @run[:status], dry_run: @config[:dry_run], batch_id: @config[:batch_id],
      state_file: @state_store.path, organization_id: @client.organization_id,
      filter_mode: @config[:filter_mode], since_at: @config[:since_at], until_at: @config[:until_at],
      channels: channels, stats: @state['stats'], failures: @state['failures'],
      free_disk_gb: @disk_guard.free_gb, paused_reason: @run[:paused_reason]
    )
  end

  def clamp_page_take(current_take, max_take)
    max_take.is_a?(Integer) && max_take.positive? ? [current_take, max_take].min : current_take
  end
end
