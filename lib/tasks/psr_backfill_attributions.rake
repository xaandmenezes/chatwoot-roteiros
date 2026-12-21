namespace :psr do
  desc 'Backfill structured 5-layer conversation attributions and funnel stage transitions idempotently (DRY_RUN=true by default)'
  task :backfill_attributions, [:account_id, :days_back, :max_conversations, :since, :cursor_id] => :environment do |_task, args|
    Psr::AttributionBackfill::RakeRunner.run(args)
  end

  desc 'Roll back attribution backfill changes using a JSONL snapshot file (DRY_RUN=true by default)'
  task :rollback_attributions, [:account_id, :snapshot_path] => :environment do |_task, args|
    Psr::AttributionBackfill::RakeRunner.run_rollback(args)
  end
end
