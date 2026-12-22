namespace :psr do
  namespace :assignments do
    desc 'Reset legacy assignments, recalculate last_activity_at, and route new leads (dry-run by default; pass APPLY=true)'
    task :reset, [:account_id] => :environment do |_task, args|
      account_id = Integer(args[:account_id] || ENV.fetch('ACCOUNT_ID', '1'), 10)
      inbox_id = Integer(ENV.fetch('INBOX_ID', nil).to_s, 10, exception: false)
      preferred_agent_email = ENV.fetch('PREFERRED_AGENT_EMAIL', Psr::NewLeadRoutingPolicy.preferred_agent_email)
      max_age_days = Integer(ENV.fetch('MAX_AGE_DAYS', Psr::NewLeadRoutingPolicy.max_age_days.to_s), 10)
      max_messages = Integer(ENV.fetch('MAX_MESSAGES', Psr::NewLeadRoutingPolicy.max_messages.to_s), 10)
      default_team_name = ENV.fetch('DEFAULT_TEAM_NAME', Psr::AssignmentResetService::DEFAULT_TEAM_NAME)
      update_policy = ActiveModel::Type::Boolean.new.cast(ENV.fetch('UPDATE_POLICY', 'true'))
      apply = ActiveModel::Type::Boolean.new.cast(ENV.fetch('APPLY', 'false'))

      result = Psr::AssignmentResetService.new(
        account_id: account_id,
        inbox_id: inbox_id,
        preferred_agent_email: preferred_agent_email,
        max_age_days: max_age_days,
        max_messages: max_messages,
        default_team_name: default_team_name,
        update_policy: update_policy,
        apply: apply
      ).perform

      Rails.logger.info("[psr:assignments:reset] #{result.inspect}")
      puts(result.to_json)
    end
  end
end
