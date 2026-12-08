namespace :psr do
  desc 'Deduplicate outgoing PDF ActiveStorage blobs for an account (DRY_RUN=true by default)'
  task :deduplicate_pdf_blobs, [:account_id] => :environment do |_task, args|
    account_id = args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence
    account = Psr::AccountResolver.resolve!(account_id)
    dry_run = ENV.fetch('DRY_RUN', 'true') != 'false'
    limit = ENV['LIMIT'].present? ? Integer(ENV['LIMIT'], 10) : nil

    result = Attachments::PdfBlobBackfill.new(account: account, dry_run: dry_run, limit: limit).perform
    reclaimed_mb = (result[:reclaimed_bytes] / 1.megabyte.to_f).round(2)
    mode = dry_run ? 'DRY RUN' : 'APPLIED'

    puts "[#{mode}] Account #{account.id}: groups=#{result[:groups]}, " \
         "repointed_attachments=#{result[:repointed_attachments]}, " \
         "purged_blobs=#{result[:purged_blobs]}, " \
         "reclaimed=#{reclaimed_mb} MB (#{result[:reclaimed_bytes]} bytes), " \
         "skipped_groups=#{result[:skipped_groups]}"
  end
end
