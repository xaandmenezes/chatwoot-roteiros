namespace :psr do
  desc 'Provision PSR commercial lead temperature attribute, default funnel stages, and commercial teams'
  task :commercial_setup, [:account_id] => :environment do |_task, args|
    account_id = args[:account_id].presence || ENV.fetch('ACCOUNT_ID', nil).presence
    accounts = account_id.present? ? [Account.find(account_id)] : Account.active.order(:id)

    accounts.each do |account|
      Psr::CommercialSetupService.ensure_for_account!(account)
      teams = Psr::CommercialSetupService.ensure_teams!(account)
      puts "Conta #{account.id} (#{account.name}): etapas=#{account.psr_funnel_stages.count}, " \
           "sales_team=#{teams[:sales]&.name || 'none'}, post_sale_team=#{teams[:post_sale]&.name || 'none'}"
    end
  end
end
