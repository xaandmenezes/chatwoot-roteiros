class Psr::AttributionBackfill::Reporter
  def self.format_lines(result)
    mode = result.dry_run ? 'DRY RUN' : 'APPLIED'
    lines = [
      "[#{mode}] psr:backfill_attributions account_id=#{result.account_id} inbox_id=#{result.inbox_id || 'all'}",
      format_config_line(result),
      format_totals_line(result),
      format_layers_line(result.by_method),
      format_remote_and_funnel_line(result)
    ]
    lines << "  sample_display_ids=#{result.sample_display_ids.join(',')}" if result.sample_display_ids.any?
    lines << format_snapshot_line(result) if result.snapshot_path.present?
    lines << format_resume_line(result) if resume_available?(result)
    lines
  end

  class << self
    private

    def format_snapshot_line(result)
      entries = result.snapshot_entries.to_i
      base = "  snapshot_path=#{result.snapshot_path} snapshot_entries=#{entries}"
      return base unless !result.dry_run && entries.positive?

      "#{base} rollback_hint=DRY_RUN=true bundle exec rake 'psr:rollback_attributions[#{result.account_id},#{result.snapshot_path}]'"
    end

    def resume_available?(result)
      result.capped && result.stopped_at.present? && result.stopped_id.present?
    end

    def format_config_line(result)
      window = result.since ? "since=#{result.since.utc.iso8601(6)}" : "days_back=#{result.days_back}"
      cursor = result.cursor_id ? " cursor_id=#{result.cursor_id}" : ''
      until_part = result.until_at ? " until_at=#{result.until_at.utc.iso8601(6)}" : ''
      "  #{window}#{cursor}#{until_part} max_conversations=#{result.max_conversations} " \
        "batch_size=#{result.batch_size} enrich_remote=#{result.enrich_remote} " \
        "force_re_enrich=#{result.force_re_enrich} " \
        "sync_stage_transitions=#{result.sync_stage_transitions} include_contact_labels=#{result.include_contact_labels}"
    end

    def format_totals_line(result)
      "  inspected=#{result.inspected} skipped_groups=#{result.skipped_groups} " \
        "eligible=#{result.eligible} created=#{result.created} upgraded=#{result.upgraded} " \
        "updated=#{result.updated} preserved=#{result.preserved} unmatched=#{result.unmatched} errors=#{result.errors}"
    end

    def format_layers_line(by_method)
      formatted = by_method.sort_by { |method, _count| -Psr::ConversationAttribution::CONFIDENCE_BY_METHOD.fetch(method, 0) }
                           .map { |method, count| "#{method}=#{count}" }
                           .join(' ')
      "  layers: #{formatted.presence || 'none'}"
    end

    def format_remote_and_funnel_line(result)
      "  remote: candidates=#{result.remote_candidates} hits=#{result.remote_hits} misses=#{result.remote_misses} " \
        "errors=#{result.remote_errors} circuit_open=#{result.remote_circuit_open} | " \
        "metadata: eligible=#{result.metadata_eligible} updated=#{result.metadata_updated} | " \
        "stage_transitions: eligible=#{result.stage_transitions_eligible} created=#{result.stage_transitions_created}"
    end

    def format_resume_line(result)
      "  capped=true stopped_at=#{result.stopped_at.utc.iso8601(6)} stopped_id=#{result.stopped_id} " \
        "resume_hint=#{resume_env_vars(result).join(' ')} bundle exec rake 'psr:backfill_attributions[#{result.account_id}]'"
    end

    def resume_env_vars(result)
      [
        "DRY_RUN=#{result.dry_run}",
        ("INBOX_ID=#{result.inbox_id}" if result.inbox_id),
        "ENRICH_REMOTE=#{result.enrich_remote}",
        "FORCE_RE_ENRICH=#{result.force_re_enrich}",
        ("SNAPSHOT_PATH=#{result.snapshot_path}" if result.snapshot_path.present?),
        "SINCE=#{result.stopped_at.utc.iso8601(6)}",
        "CURSOR_ID=#{result.stopped_id}",
        "MAX_CONVERSATIONS=#{result.max_conversations}"
      ].compact
    end
  end
end
