class Psr::BacklogCleanup::Reporter
  def self.format_cleanup_lines(result)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    lines = [
      "[#{mode}] psr:cleanup_backlog account_id=#{result.account_id} inbox_id=#{result.inbox_id} batch_id=#{result.batch_id}",
      format_config_line(result),
      format_totals_line(result),
      format_reasons_line(result.reason_counts)
    ]
    lines << "  sample_display_ids=#{result.sample_resolved_display_ids.join(',')}" if result.sample_resolved_display_ids.any?
    lines << "  rollback_hint=bundle exec rake 'psr:rollback_backlog_cleanup[#{result.account_id},#{result.batch_id}]'"
    lines
  end

  def self.format_rollback_lines(result)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    [
      "[#{mode}] psr:rollback_backlog_cleanup account_id=#{result.account_id} batch_id=#{result.batch_id}",
      "  matched=#{result.matched} restored=#{result.restored} reassigned=#{result.reassigned} " \
      "skipped_changed_after_cleanup=#{result.skipped_changed_after_cleanup}"
    ]
  end

  class << self
    private

    def format_config_line(result)
      agent_days = result.agent_last_older_than_days.nil? ? 'off' : result.agent_last_older_than_days
      labels = result.protected_labels.any? ? result.protected_labels.join(',') : 'none'
      limit = result.limit || 'none'
      "  reference_at=#{result.reference_at.utc.iso8601} reference_date=#{result.reference_date.iso8601} " \
        "older_than_days=#{result.older_than_days} agent_last_older_than_days=#{agent_days} " \
        "unassign=#{result.unassign} limit=#{limit} protected_labels=#{labels}"
    end

    def format_totals_line(result)
      "  inspected=#{result.inspected} eligible=#{result.eligible} resolved=#{result.resolved} " \
        "unassigned=#{result.unassigned} kept=#{result.kept} skipped_changed_concurrently=#{result.skipped_changed_concurrently}"
    end

    def format_reasons_line(reason_counts)
      formatted = reason_counts.map { |reason, count| "#{reason}=#{count}" }.join(' ')
      "  reasons: #{formatted.presence || 'none'}"
    end
  end
end
