class UmblerImport::RakeRunner
  def self.import_pilot(args, env: ENV, output: $stdout)
    account, inbox = resolve_account_and_inbox!(args, env: env, task_name: 'umbler:import_pilot')
    result = UmblerImport::SingleChatImporter.new(
      account: account, inbox: inbox, token: env['UMBLER_API_TOKEN'], organization_id: env['UMBLER_ORGANIZATION_ID'],
      chat_id: env['CHAT_ID'], phone: env['PHONE'], channel_name: env['CHANNEL_NAME'], channel_id: env['CHANNEL_ID'],
      require_new_contact: env.fetch('REQUIRE_NEW_CONTACT', 'true') != 'false',
      dry_run: env.fetch('DRY_RUN', 'true') != 'false', batch_id: env['BATCH_ID'],
      conversation_status: env['CONVERSATION_STATUS'].presence, max_media_bytes: max_media_mb(env).megabytes
    ).perform
    output.puts(UmblerImport::SummaryBuilder.format_import_lines(result, account: account, inbox: inbox))
  end

  def self.import_bulk(args, env: ENV, output: $stdout)
    account, inbox = resolve_account_and_inbox!(args, env: env, task_name: 'umbler:import_bulk')
    result = UmblerImport::BulkImporter.new(
      account: account, inbox: inbox, output: output, **bulk_options(env)
    ).perform
    output.puts(UmblerImport::BulkReporter.format_summary_lines(result, account: account, inbox: inbox))
  end

  def self.rollback(args, env: ENV, output: $stdout)
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || env['ACCOUNT_ID'].presence)
    batch_id = args[:batch_id].presence || env['BATCH_ID'].presence
    dry_run = env.fetch('DRY_RUN', 'true') != 'false'

    result = UmblerImport::PilotRollback.new(account: account, batch_id: batch_id, dry_run: dry_run).perform
    output.puts(UmblerImport::SummaryBuilder.format_rollback_lines(result))
  end

  class << self
    private

    def resolve_account_and_inbox!(args, env:, task_name:)
      account = Psr::AccountResolver.resolve!(args[:account_id].presence || env['ACCOUNT_ID'].presence)
      inbox_id = args[:inbox_id].presence || env['INBOX_ID'].presence
      raise ArgumentError, "INBOX_ID is required (pass rake #{task_name}[ACCOUNT_ID,INBOX_ID] or INBOX_ID=...)" if inbox_id.blank?

      [account, account.inboxes.find(Integer(inbox_id, 10))]
    end

    def max_media_mb(env)
      env['MAX_MEDIA_MB'].present? ? Integer(env['MAX_MEDIA_MB'], 10) : 15
    end

    def bulk_options(env)
      bulk_source_options(env).merge(bulk_runtime_options(env))
    end

    def bulk_source_options(env)
      {
        token: env['UMBLER_API_TOKEN'], organization_id: env['UMBLER_ORGANIZATION_ID'],
        channel_ids: env['CHANNEL_IDS'], channel_names: env['CHANNEL_NAMES'],
        since_at: env['SINCE'], until_at: env['UNTIL'], filter_mode: env['FILTER_MODE'].presence,
        ryze_overlap_channel_ids: env['RYZE_OVERLAP_CHANNEL_IDS'], ryze_cutoff_at: env['RYZE_CUTOFF_AT']
      }
    end

    def bulk_runtime_options(env)
      {
        dry_run: env.fetch('DRY_RUN', 'true') != 'false', limit: env['LIMIT'].presence,
        max_media_bytes: max_media_mb(env).megabytes, skip_media: env.fetch('SKIP_MEDIA', 'false') == 'true',
        conversation_status: env['CONVERSATION_STATUS'].presence,
        batch_id: env['BATCH_ID'], state_file: env['STATE_FILE'],
        min_free_disk_gb: env['MIN_FREE_DISK_GB'].presence || UmblerImport::DiskGuard::DEFAULT_MIN_FREE_GB,
        request_interval_ms: env['REQUEST_INTERVAL_MS'].presence || UmblerImport::BulkImporter::DEFAULT_REQUEST_INTERVAL_MS,
        page_size: env['PAGE_SIZE'].presence || UmblerImport::BulkImporter::DEFAULT_PAGE_SIZE,
        max_consecutive_errors: env['MAX_CONSECUTIVE_ERRORS'].presence || UmblerImport::BulkImporter::DEFAULT_MAX_CONSECUTIVE_ERRORS,
        progress_every: env['PROGRESS_EVERY'].presence || UmblerImport::BulkImporter::DEFAULT_PROGRESS_EVERY
      }
    end
  end
end
