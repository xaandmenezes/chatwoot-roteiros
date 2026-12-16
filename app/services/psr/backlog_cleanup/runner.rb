class Psr::BacklogCleanup::Runner
  BATCH_ID_ATTR = 'psr_backlog_cleanup_batch_id'.freeze
  METADATA_ATTR = 'psr_backlog_cleanup'.freeze
  SAMPLE_DISPLAY_ID_LIMIT = 20

  Result = Struct.new(
    :dry_run, :account_id, :inbox_id, :batch_id, :reference_at, :reference_date,
    :older_than_days, :agent_last_older_than_days, :protected_labels, :unassign, :limit,
    :inspected, :eligible, :resolved, :unassigned, :kept, :skipped_changed_concurrently,
    :reason_counts, :sample_resolved_display_ids,
    keyword_init: true
  )

  def initialize(account:, inbox:, **options)
    @account = account
    @inbox = inbox
    @config = Psr::BacklogCleanup::Config.build(options)
  end

  def perform
    Psr::BacklogCleanup::Config.validate!(account: @account, inbox: @inbox, config: @config)
    @reference_date = Psr::BacklogCleanup::Config.reference_date(account: @account, reference_at: @config[:reference_at])
    @loader = Psr::BacklogCleanup::ChunkLoader.new(account: @account)
    @classifier = Psr::BacklogCleanup::Classifier.new(inbox: @inbox, config: @config, reference_date: @reference_date)
    @stats = initial_stats

    process_open_conversations!
    build_result
  end

  private

  def initial_stats
    {
      inspected: 0, eligible: 0, resolved: 0, unassigned: 0, kept: 0,
      skipped_changed_concurrently: 0, reason_counts: Hash.new(0), sample_resolved_display_ids: []
    }
  end

  def process_open_conversations!
    open_conversations_scope.find_in_batches(batch_size: @config[:chunk_size]) do |chunk|
      candidates = classify_chunk(chunk)
      apply_chunk!(candidates) if !@config[:dry_run] && candidates.any?
      break if limit_reached?
    end
  end

  def open_conversations_scope
    @account.conversations
            .where(inbox_id: @inbox.id, status: :open)
            .includes(:contact, :contact_inbox)
  end

  def classify_chunk(chunk)
    chunk_data = @loader.load(chunk)
    candidates = []

    chunk.each do |conversation|
      break if limit_reached?

      decision = @classifier.classify(conversation, chunk_data)
      @stats[:inspected] += 1
      @stats[:reason_counts][decision.reason] += 1
      record_decision!(conversation, decision, candidates)
    end
    candidates
  end

  def record_decision!(conversation, decision, candidates)
    if decision.action == :resolve
      record_resolve_candidate!(conversation, decision, candidates)
    else
      @stats[:kept] += 1
    end
  end

  def record_resolve_candidate!(conversation, decision, candidates)
    @stats[:eligible] += 1
    @stats[:unassigned] += 1 if @config[:dry_run] && will_unassign?(conversation)
    if @stats[:sample_resolved_display_ids].size < SAMPLE_DISPLAY_ID_LIMIT
      @stats[:sample_resolved_display_ids] << conversation.display_id
    end
    candidates << [conversation, decision]
  end

  def apply_chunk!(candidates)
    @applied_at = Time.current.utc
    candidate_ids = candidates.map { |conversation, _| conversation.id }

    ActiveRecord::Base.transaction do
      locked_by_id = lock_conversations(candidate_ids)
      live_max_by_conv = @loader.max_chat_timestamps(locked_by_id.keys)
      candidates.each { |original, decision| apply_single!(locked_by_id[original.id], original, decision, live_max_by_conv[original.id]) }
    end
  end

  def lock_conversations(candidate_ids)
    @account.conversations
            .where(inbox_id: @inbox.id, id: candidate_ids)
            .order(:id)
            .lock
            .index_by(&:id)
  end

  def apply_single!(locked, original, decision, live_max_at)
    if changed_concurrently?(locked, original, decision, live_max_at)
      @stats[:skipped_changed_concurrently] += 1
      return
    end

    updates = build_resolution_updates(locked, decision)
    # Bypass callbacks so mass backlog cleanup never triggers webhooks, Sidekiq storms, activity spam, or ReportingEvent distortion.
    locked.update_columns(updates) # rubocop:disable Rails/SkipsModelValidations
    @stats[:resolved] += 1
    @stats[:unassigned] += 1 if updates.key?(:assignee_id)
  end

  def changed_concurrently?(locked, original, decision, live_max_at)
    return true unless locked&.open?
    return true if locked.psr_funnel_stage_id.present? || locked.assignee_id != original.assignee_id
    return true if newer_timestamp?(locked.last_activity_at, original.last_activity_at)

    newer_timestamp?(live_max_at, decision.last_chat_message_at)
  end

  def newer_timestamp?(current_time, previous_time)
    return false if current_time.nil?
    return true if previous_time.nil?

    current_time > previous_time
  end

  def build_resolution_updates(conversation, decision)
    unassigning = will_unassign?(conversation)
    updates = {
      status: Conversation.statuses.fetch('resolved'),
      waiting_since: nil,
      status_changed_at: decision.activity_at || conversation.last_activity_at || @applied_at,
      additional_attributes: stamped_additional_attributes(conversation, decision, unassigning)
    }
    updates[:assignee_id] = nil if unassigning
    updates
  end

  def will_unassign?(conversation)
    @config[:unassign] && conversation.assignee_id.present?
  end

  def stamped_additional_attributes(conversation, decision, unassigning)
    attrs = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.deep_dup : {}
    attrs[BATCH_ID_ATTR] = @config[:batch_id]
    attrs[METADATA_ATTR] = cleanup_metadata(conversation, decision, unassigning)
    attrs
  end

  def cleanup_metadata(conversation, decision, unassigning)
    {
      'batch_id' => @config[:batch_id], 'reason' => decision.reason, 'unassigned' => unassigning,
      'cleaned_at' => @applied_at.utc.iso8601(6), 'reference_at' => @config[:reference_at].utc.iso8601,
      'previous_status' => conversation.status, 'previous_assignee_id' => conversation.assignee_id,
      'previous_waiting_since' => conversation.waiting_since&.utc&.iso8601(6),
      'previous_status_changed_at' => conversation.status_changed_at&.utc&.iso8601(6),
      'previous_last_activity_at' => conversation.last_activity_at&.utc&.iso8601(6)
    }
  end

  def limit_reached?
    @config[:limit].present? && @stats[:eligible] >= @config[:limit]
  end

  def build_result
    Result.new(**result_config_attributes, **result_stats_attributes)
  end

  def result_config_attributes
    {
      dry_run: @config[:dry_run], account_id: @account.id, inbox_id: @inbox.id, batch_id: @config[:batch_id],
      reference_at: @config[:reference_at], reference_date: @reference_date,
      older_than_days: @config[:older_than_days], agent_last_older_than_days: @config[:agent_last_older_than_days],
      protected_labels: @config[:protected_labels], unassign: @config[:unassign], limit: @config[:limit]
    }
  end

  def result_stats_attributes
    {
      inspected: @stats[:inspected], eligible: @stats[:eligible], resolved: @stats[:resolved],
      unassigned: @stats[:unassigned], kept: @stats[:kept],
      skipped_changed_concurrently: @stats[:skipped_changed_concurrently],
      reason_counts: @stats[:reason_counts].sort.to_h,
      sample_resolved_display_ids: @stats[:sample_resolved_display_ids]
    }
  end
end
