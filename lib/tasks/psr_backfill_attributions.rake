namespace :psr do
  desc 'Backfill structured 5-layer conversation attributions and funnel stage transitions idempotently (DRY_RUN=true by default)'
  task :backfill_attributions, [:account_id, :days_back, :max_conversations, :since, :cursor_id] => :environment do |_task, args|
    Psr::AttributionBackfill::RakeRunner.run(args)
  end
end
