namespace :psr do
  desc 'Rename legacy attribution origin labels (origem-meta-ads/origem-link-rastreado) to the current titles'
  task :attribution_rename_origin_labels, [:account_id] => :environment do |_task, args|
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence)
    renamed = Psr::AttributionOriginLabelRenamer.new(account).perform

    if renamed.empty?
      puts "Nenhum label legado encontrado na conta #{account.id}."
    else
      renamed.each { |entry| puts "Conta #{account.id}: #{entry[:legacy]} -> #{entry[:replacement]}" }
    end
  end
end
