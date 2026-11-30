namespace :psr do
  desc 'Enqueue track enrichment for recent conversations'
  task :backfill_track_enrichment, [:days] => :environment do |_task, args|
    days = args[:days].present? ? Integer(args[:days], 10) : 30
    Psr::BackfillTrackEnrichmentJob.perform_later(days)
    puts "PSR track enrichment backfill enqueued for #{days} days."
  end
end
