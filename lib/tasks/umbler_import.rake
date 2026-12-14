namespace :umbler do
  desc 'Import 1 complete Umbler Talk chat into a Chatwoot Channel::Api inbox (DRY_RUN=true by default)'
  task :import_pilot, [:account_id, :inbox_id] => :environment do |_task, args|
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence)
    inbox_id = args[:inbox_id].presence || ENV.fetch('INBOX_ID', nil).presence
    raise ArgumentError, 'INBOX_ID is required (pass rake umbler:import_pilot[ACCOUNT_ID,INBOX_ID] or INBOX_ID=...)' if inbox_id.blank?

    inbox = account.inboxes.find(Integer(inbox_id, 10))
    max_media_mb = ENV['MAX_MEDIA_MB'].present? ? Integer(ENV['MAX_MEDIA_MB'], 10) : 15
    result = UmblerImport::SingleChatImporter.new(
      account: account, inbox: inbox, token: ENV.fetch('UMBLER_API_TOKEN', nil),
      organization_id: ENV.fetch('UMBLER_ORGANIZATION_ID', nil), chat_id: ENV.fetch('CHAT_ID', nil),
      phone: ENV.fetch('PHONE', nil), channel_name: ENV.fetch('CHANNEL_NAME', nil), channel_id: ENV.fetch('CHANNEL_ID', nil),
      require_new_contact: ENV.fetch('REQUIRE_NEW_CONTACT', 'true') != 'false',
      dry_run: ENV.fetch('DRY_RUN', 'true') != 'false', batch_id: ENV.fetch('BATCH_ID', nil),
      conversation_status: ENV.fetch('CONVERSATION_STATUS', nil).presence, max_media_bytes: max_media_mb.megabytes
    ).perform
    puts UmblerImport::SummaryBuilder.format_import_lines(result, account: account, inbox: inbox)
  end

  desc 'Rollback a pilot Umbler import batch by umbler_import_batch_id (DRY_RUN=true by default)'
  task :rollback_pilot, [:account_id, :batch_id] => :environment do |_task, args|
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence)
    batch_id = args[:batch_id].presence || ENV.fetch('BATCH_ID', nil).presence
    dry_run = ENV.fetch('DRY_RUN', 'true') != 'false'

    result = UmblerImport::PilotRollback.new(account: account, batch_id: batch_id, dry_run: dry_run).perform
    puts UmblerImport::SummaryBuilder.format_rollback_lines(result)
  end
end
