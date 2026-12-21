class Psr::AttributionBackfill::Runner
  SAMPLE_DISPLAY_ID_LIMIT = 20

  Result = Struct.new(
    :dry_run, :account_id, :inbox_id, :days_back, :since, :cursor_id, :until_at,
    :max_conversations, :batch_size, :enrich_remote, :force_re_enrich, :snapshot_path, :snapshot_entries,
    :sync_stage_transitions, :include_contact_labels,
    :inspected, :skipped_groups, :eligible, :created, :upgraded, :updated, :preserved, :unmatched, :errors,
    :by_method, :remote_candidates, :remote_hits, :remote_misses, :remote_errors, :remote_circuit_open,
    :metadata_eligible, :metadata_updated, :stage_transitions_eligible, :stage_transitions_created,
    :capped, :stopped_at, :stopped_id, :sample_display_ids,
    keyword_init: true
  )

  def initialize(account:, client: Psr::TrackClient.new, **options)
    @account = account
    @client = client
    @config = Psr::AttributionBackfill::Config.build(options)
  end

  def perform
    Psr::AttributionBackfill::Config.validate!(account: @account, config: @config)
    prepare_collaborators!
    process_batches!
    build_result
  end

  private

  def prepare_collaborators!
    @loader = Psr::AttributionBackfill::ChunkLoader.new(account: @account, config: @config)
    @resolver = Psr::AttributionBackfill::CandidateResolver.new(
      account: @account,
      include_contact_labels: @config[:include_contact_labels]
    )
    @remote_enricher = Psr::AttributionBackfill::RemoteEnricher.new(config: @config, client: @client)
    @snapshot_store = Psr::AttributionBackfill::SnapshotStore.new(path: @config[:snapshot_path], enabled: !@config[:dry_run])
    @applier = Psr::AttributionBackfill::Applier.new(
      config: @config, remote_enricher: @remote_enricher, snapshot_store: @snapshot_store
    )
    @stage_backfiller = Psr::AttributionBackfill::StageTransitionBackfiller.new(account: @account, dry_run: @config[:dry_run])
    @stats = initial_stats
  end

  def initial_stats
    {
      inspected: 0, skipped_groups: 0, eligible: 0, created: 0, upgraded: 0, updated: 0,
      preserved: 0, unmatched: 0, errors: 0, by_method: Hash.new(0),
      remote_candidates: 0, remote_hits: 0, remote_misses: 0, remote_errors: 0,
      metadata_eligible: 0, metadata_updated: 0, stage_transitions_eligible: 0, stage_transitions_created: 0,
      capped: false, stopped_at: nil, stopped_id: nil, sample_display_ids: []
    }
  end

  def process_batches!
    cursor_time = @config[:cursor_id].present? ? @config[:since] : nil
    cursor_id = @config[:cursor_id]

    loop do
      remaining = @config[:max_conversations] - @stats[:inspected]
      break unless remaining.positive?

      batch = @loader.fetch_batch(cursor_time: cursor_time, cursor_id: cursor_id, limit: [remaining, @config[:batch_size]].min)
      break if batch.empty?

      process_chunk(batch)
      cursor_time = @stats[:stopped_at]
      cursor_id = @stats[:stopped_id]
      check_capped!(cursor_time, cursor_id) if @stats[:inspected] >= @config[:max_conversations]
    end
  end

  def check_capped!(cursor_time, cursor_id)
    next_row = @loader.fetch_batch(cursor_time: cursor_time, cursor_id: cursor_id, limit: 1)
    @stats[:capped] = next_row.any?
  end

  def process_chunk(batch)
    chunk_data = @loader.load(batch)
    batch.each do |conversation|
      @stats[:inspected] += 1
      @stats[:stopped_at] = conversation.created_at
      @stats[:stopped_id] = conversation.id
      process_conversation(conversation, chunk_data)
    end
  end

  def process_conversation(conversation, chunk_data)
    if Psr::MessageEligibility.group_conversation?(conversation)
      @stats[:skipped_groups] += 1
      return
    end

    apply_attribution(conversation, chunk_data)
    apply_stage_transitions(conversation, chunk_data) if @config[:sync_stage_transitions]
  rescue StandardError => e
    @stats[:errors] += 1
    Rails.logger.warn("PSR attribution backfill failed for conversation=#{conversation.id} (#{e.class}: #{e.message})")
  end

  def apply_attribution(conversation, chunk_data)
    existing = chunk_data.attributions[conversation.id]
    candidate = @resolver.resolve(conversation: conversation, chunk_data: chunk_data)
    metadata = @resolver.resolve_metadata(conversation: conversation, chunk_data: chunk_data)
    outcome = @applier.call(conversation: conversation, existing: existing, candidate: candidate, metadata: metadata)
    record_attribution_outcome(conversation, outcome)
  end

  def apply_stage_transitions(conversation, chunk_data)
    outcome = @stage_backfiller.call(
      conversation: conversation,
      labels: chunk_data.conversation_labels[conversation.id],
      active_stage_ids: chunk_data.active_stage_ids[conversation.id]
    )
    @stats[:stage_transitions_eligible] += outcome.eligible
    @stats[:stage_transitions_created] += outcome.created
  end

  def record_attribution_outcome(conversation, outcome)
    record_action_stats(conversation, outcome)
    record_remote_stats(outcome)
    @stats[:metadata_eligible] += 1 if outcome.metadata_eligible
    @stats[:metadata_updated] += 1 if outcome.metadata_updated
  end

  def record_action_stats(conversation, outcome)
    case outcome.action
    when :would_create, :would_upgrade, :would_enrich
      record_eligible_layer(conversation, outcome.resolution_method)
    when :created, :upgraded, :updated
      @stats[outcome.action] += 1
      record_eligible_layer(conversation, outcome.resolution_method)
    when :preserved then @stats[:preserved] += 1
    when :unmatched then @stats[:unmatched] += 1
    end
  end

  def record_eligible_layer(conversation, resolution_method)
    @stats[:eligible] += 1
    @stats[:by_method][resolution_method] += 1 if resolution_method.present?
    @stats[:sample_display_ids] << conversation.display_id if @stats[:sample_display_ids].size < SAMPLE_DISPLAY_ID_LIMIT
  end

  def record_remote_stats(outcome)
    @stats[:remote_candidates] += 1 if outcome.remote_candidate
    case outcome.remote_status
    when :hit then @stats[:remote_hits] += 1
    when :miss then @stats[:remote_misses] += 1
    when :error then @stats[:remote_errors] += 1
    end
  end

  def build_result
    Result.new(
      **result_config_attributes,
      **@stats.merge(
        by_method: @stats[:by_method].dup,
        remote_circuit_open: @remote_enricher.circuit_open?,
        snapshot_entries: @snapshot_store.recorded_count
      )
    )
  end

  def result_config_attributes
    {
      dry_run: @config[:dry_run], account_id: @account.id, inbox_id: @config[:inbox_id],
      days_back: @config[:days_back], since: @config[:since], cursor_id: @config[:cursor_id], until_at: @config[:until_at],
      max_conversations: @config[:max_conversations], batch_size: @config[:batch_size],
      enrich_remote: @config[:enrich_remote], force_re_enrich: @config[:force_re_enrich],
      snapshot_path: @config[:snapshot_path], sync_stage_transitions: @config[:sync_stage_transitions],
      include_contact_labels: @config[:include_contact_labels]
    }
  end
end
