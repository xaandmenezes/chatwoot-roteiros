class Psr::AttributionBackfill::RakeRunner
  OPTIONAL_ENV_KEYS = {
    'INBOX_ID' => :inbox_id,
    'DAYS_BACK' => :days_back,
    'SINCE' => :since,
    'CURSOR_ID' => :cursor_id,
    'UNTIL_AT' => :until_at,
    'MAX_CONVERSATIONS' => :max_conversations,
    'BATCH_SIZE' => :batch_size,
    'ENRICH_REMOTE' => :enrich_remote,
    'SYNC_STAGE_TRANSITIONS' => :sync_stage_transitions,
    'INCLUDE_CONTACT_LABELS' => :include_contact_labels,
    'SLEEP_MS' => :sleep_ms,
    'MAX_REMOTE_FAILURES' => :max_remote_failures
  }.freeze

  def self.run(args, env: ENV, output: $stdout)
    account = Psr::AccountResolver.resolve!(args[:account_id].presence || env['ACCOUNT_ID'].presence)
    options = build_options(args, env: env)
    result = Psr::AttributionBackfill::Runner.new(account: account, **options).perform
    output.puts(Psr::AttributionBackfill::Reporter.format_lines(result))
    result
  end

  class << self
    private

    def build_options(args, env:)
      options = { dry_run: env.fetch('DRY_RUN', 'true') }
      OPTIONAL_ENV_KEYS.each do |env_key, option_key|
        options[option_key] = env[env_key] if env[env_key].present?
      end
      merge_positional_args!(options, args)
      options
    end

    def merge_positional_args!(options, args)
      %i[days_back max_conversations since cursor_id].each do |key|
        options[key] = args[key] if args[key].present?
      end
    end
  end
end
