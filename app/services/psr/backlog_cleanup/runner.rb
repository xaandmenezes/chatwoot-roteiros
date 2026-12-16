class Psr::BacklogCleanup::Runner
  BATCH_ID_ATTR = Psr::BacklogCleanup::BatchApplier::BATCH_ID_ATTR
  METADATA_ATTR = Psr::BacklogCleanup::BatchApplier::METADATA_ATTR
  WRITE_SLICE_SIZE = Psr::BacklogCleanup::BatchApplier::WRITE_SLICE_SIZE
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
    prepare_collaborators!
    process_open_conversations!
    Psr::BacklogCleanup::CacheInvalidator.invalidate!(@account) if !@config[:dry_run] && @stats[:resolved].positive?
    build_result
  end

  private

  def prepare_collaborators!
    @reference_date = Psr::BacklogCleanup::Config.reference_date(account: @account, reference_at: @config[:reference_at])
    @loader = Psr::BacklogCleanup::ChunkLoader.new(account: @account)
    @classifier = Psr::BacklogCleanup::Classifier.new(config: @config, reference_date: @reference_date)
    @applier = Psr::BacklogCleanup::BatchApplier.new(account: @account, inbox: @inbox, config: @config, loader: @loader)
    @stats = initial_stats
  end

  def initial_stats
    {
      inspected: 0, eligible: 0, resolved: 0, unassigned: 0, kept: 0,
      skipped_changed_concurrently: 0, reason_counts: Hash.new(0), sample_resolved_display_ids: []
    }
  end

  def process_open_conversations!
    open_conversations_scope.find_in_batches(batch_size: @config[:chunk_size]) do |chunk|
      candidates = classify_chunk(chunk)
      merge_apply_outcome!(@applier.apply_chunk!(candidates)) if !@config[:dry_run] && candidates.any?
      break if limit_reached?
    end
  end

  def open_conversations_scope
    @account.conversations
            .where(inbox_id: @inbox.id, status: :open)
            .includes(:inbox, :contact, :contact_inbox)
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
    if @config[:dry_run]
      @stats[:unassigned] += 1 if @config[:unassign] && conversation.assignee_id.present?
      record_sample_display_id!(conversation.display_id)
    end
    candidates << [conversation, decision]
  end

  def merge_apply_outcome!(outcome)
    @stats[:resolved] += outcome.resolved
    @stats[:unassigned] += outcome.unassigned
    @stats[:skipped_changed_concurrently] += outcome.skipped_changed_concurrently
    outcome.resolved_display_ids.each { |display_id| record_sample_display_id!(display_id) }
  end

  def record_sample_display_id!(display_id)
    @stats[:sample_resolved_display_ids] << display_id if @stats[:sample_resolved_display_ids].size < SAMPLE_DISPLAY_ID_LIMIT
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
