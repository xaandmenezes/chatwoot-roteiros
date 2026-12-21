namespace :psr do
  desc 'Backfill missing whatsapp_jid on direct Ryze conversations idempotently (DRY_RUN=true by default)'
  task :backfill_whatsapp_jid, [:account_id, :inbox_id] => :environment do |_task, args|
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || ENV['ACCOUNT_ID'].presence)
    inbox_id = args[:inbox_id].presence || ENV['INBOX_ID'].presence || ENV['RYZE_INBOX_ID'].presence
    raise ArgumentError, 'Inbox ID is required (pass inbox_id arg or set RYZE_INBOX_ID)' if inbox_id.blank?

    inbox = account.inboxes.find(Integer(inbox_id, 10))
    batch_size = ENV['BATCH_SIZE'].presence || Psr::RyzeJidBackfill::DEFAULT_BATCH_SIZE
    result = Psr::RyzeJidBackfill.new(
      account: account,
      inbox: inbox,
      dry_run: ENV.fetch('DRY_RUN', 'true'),
      max_conversations: ENV['MAX_CONVERSATIONS'].presence,
      batch_size: batch_size
    ).perform

    puts Psr::RyzeJidBackfill.format_summary(result)
  end
end
