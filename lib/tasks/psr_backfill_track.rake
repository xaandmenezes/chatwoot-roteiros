namespace :psr do
  desc 'Enqueue track enrichment for recent conversations of one account, capped per run'
  task :backfill_track_enrichment, [:account_id, :days, :max_conversations, :since] => :environment do |_task, args|
    account_id = args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence
    account = Psr::AccountResolver.resolve!(account_id)

    job = Psr::BackfillTrackEnrichmentJob
    days = args[:days].present? ? Integer(args[:days], 10) : job::DEFAULT_DAYS_BACK
    max_conversations = args[:max_conversations].present? ? Integer(args[:max_conversations], 10) : job::DEFAULT_MAX_CONVERSATIONS
    since = args[:since].presence

    job.perform_later(account.id, days, max_conversations, since)
    puts "PSR track backfill enqueued for account #{account.id} (#{days} days, max #{max_conversations})."
    puts "Resume from #{since} if the run is capped." if since
  end
end
