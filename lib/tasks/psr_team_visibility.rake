namespace :psr do
  namespace :team_visibility do
    desc 'Clear legacy assignee_id/team_id on an inbox (dry-run by default; pass APPLY=true to execute)'
    task :clear_legacy_assignments, [:account_id, :inbox_id] => :environment do |_task, args|
      account_id = Integer(args[:account_id] || ENV.fetch('ACCOUNT_ID'), 10)
      inbox_id = Integer(args[:inbox_id] || ENV.fetch('INBOX_ID'), 10)
      exclude_team_ids = ENV.fetch('EXCLUDE_TEAM_IDS', '').split(',').filter_map { |raw| Integer(raw.strip, 10, exception: false) }
      apply = ActiveModel::Type::Boolean.new.cast(ENV.fetch('APPLY', 'false'))

      result = Psr::TeamVisibility::LegacyCleanupService.new(
        account_id: account_id,
        inbox_id: inbox_id,
        exclude_team_ids: exclude_team_ids,
        apply: apply
      ).perform

      Rails.logger.info("[psr:team_visibility:clear_legacy_assignments] #{result.inspect}")
      puts(result.to_json)
    end
  end
end
