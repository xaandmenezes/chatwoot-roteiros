namespace :psr do
  desc 'Resolve stale open conversations in an inbox deterministically with protections (DRY_RUN=true by default)'
  task :cleanup_backlog, [:account_id, :inbox_id] => :environment do |_task, args|
    Psr::BacklogCleanup::RakeRunner.cleanup(args)
  end

  desc 'Rollback a psr:cleanup_backlog batch safely by batch_id (DRY_RUN=true by default)'
  task :rollback_backlog_cleanup, [:account_id, :batch_id] => :environment do |_task, args|
    Psr::BacklogCleanup::RakeRunner.rollback(args)
  end
end
