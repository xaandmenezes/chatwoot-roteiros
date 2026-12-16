class Psr::BacklogCleanup::RakeRunner
  def self.cleanup(args, env: ENV, output: $stdout)
    account, inbox = resolve_account_and_inbox!(args, env: env)
    result = Psr::BacklogCleanup::Runner.new(account: account, inbox: inbox, **cleanup_options(env)).perform
    output.puts(Psr::BacklogCleanup::Reporter.format_cleanup_lines(result))
    result
  end

  def self.rollback(args, env: ENV, output: $stdout)
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || env['ACCOUNT_ID'].presence)
    batch_id = args[:batch_id].presence || env['BATCH_ID'].presence
    dry_run = Psr::BacklogCleanup::Config.parse_boolean!(env.fetch('DRY_RUN', 'true'), 'DRY_RUN')

    result = Psr::BacklogCleanup::Rollback.new(account: account, batch_id: batch_id, dry_run: dry_run).perform
    output.puts(Psr::BacklogCleanup::Reporter.format_rollback_lines(result))
    result
  end

  class << self
    private

    def resolve_account_and_inbox!(args, env:)
      account = Psr::AccountResolver.resolve!(args[:account_id].presence || env['ACCOUNT_ID'].presence)
      inbox_id = args[:inbox_id].presence || env['INBOX_ID'].presence
      raise ArgumentError, 'INBOX_ID is required (pass rake psr:cleanup_backlog[ACCOUNT_ID,INBOX_ID] or INBOX_ID=...)' if inbox_id.blank?

      [account, account.inboxes.find(Integer(inbox_id.to_s.strip, 10))]
    end

    def cleanup_options(env)
      options = {
        dry_run: env.fetch('DRY_RUN', 'true'),
        batch_id: env['BATCH_ID'].presence,
        unassign: env.fetch('UNASSIGN', 'true'),
        limit: env['LIMIT'].presence,
        reference_at: env['REFERENCE_AT'].presence
      }
      merge_optional_env_options!(options, env)
      options
    end

    def merge_optional_env_options!(options, env)
      options[:older_than_days] = env['OLDER_THAN_DAYS'] if env['OLDER_THAN_DAYS'].present?
      options[:agent_last_older_than_days] = env['AGENT_LAST_OLDER_THAN_DAYS'] if env['AGENT_LAST_OLDER_THAN_DAYS'].present?
      options[:protected_labels] = env['PROTECT_LABELS'] if env['PROTECT_LABELS'].present?
      options[:chunk_size] = env['CHUNK_SIZE'] if env['CHUNK_SIZE'].present?
    end
  end
end
