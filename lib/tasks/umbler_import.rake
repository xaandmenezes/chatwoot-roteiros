namespace :umbler do
  desc 'Import 1 complete Umbler Talk chat into a Chatwoot Channel::Api inbox (DRY_RUN=true by default)'
  task :import_pilot, [:account_id, :inbox_id] => :environment do |_task, args|
    UmblerImport::RakeRunner.import_pilot(args)
  end

  desc 'Import Umbler Talk chats in resumable bulk batches into a Chatwoot Channel::Api inbox (DRY_RUN=true by default)'
  task :import_bulk, [:account_id, :inbox_id] => :environment do |_task, args|
    UmblerImport::RakeRunner.import_bulk(args)
  end

  desc 'Rollback a pilot Umbler import batch by umbler_import_batch_id (DRY_RUN=true by default)'
  task :rollback_pilot, [:account_id, :batch_id] => :environment do |_task, args|
    UmblerImport::RakeRunner.rollback(args)
  end

  desc 'Rollback a bulk Umbler import batch safely, preserving merged live conversations (DRY_RUN=true by default)'
  task :rollback_batch, [:account_id, :batch_id] => :environment do |_task, args|
    UmblerImport::RakeRunner.rollback(args)
  end
end
