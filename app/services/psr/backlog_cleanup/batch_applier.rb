class Psr::BacklogCleanup::BatchApplier
  BATCH_ID_ATTR = 'psr_backlog_cleanup_batch_id'.freeze
  METADATA_ATTR = 'psr_backlog_cleanup'.freeze
  WRITE_SLICE_SIZE = 100

  Outcome = Data.define(:resolved, :unassigned, :skipped_changed_concurrently, :resolved_display_ids)

  def initialize(account:, inbox:, config:, loader:)
    @account = account
    @inbox = inbox
    @config = config
    @loader = loader
  end

  def apply_chunk!(candidates)
    @applied_at = Time.current.utc
    @counts = { resolved: 0, unassigned: 0, skipped: 0, display_ids: [] }
    candidates.each_slice(WRITE_SLICE_SIZE) { |slice| apply_slice!(slice) }
    Outcome.new(
      resolved: @counts[:resolved], unassigned: @counts[:unassigned],
      skipped_changed_concurrently: @counts[:skipped], resolved_display_ids: @counts[:display_ids]
    )
  end

  private

  def apply_slice!(slice)
    candidate_ids = slice.map { |conversation, _| conversation.id }

    ActiveRecord::Base.transaction do
      locked_by_id = lock_conversations(candidate_ids)
      live_max_by_conv = @loader.max_chat_timestamps(locked_by_id.keys)
      slice.each { |original, decision| apply_single!(locked_by_id[original.id], original, decision, live_max_by_conv[original.id]) }
    end
  end

  def lock_conversations(candidate_ids)
    @account.conversations
            .where(inbox_id: @inbox.id, id: candidate_ids)
            .order(:id)
            .lock('FOR UPDATE SKIP LOCKED')
            .index_by(&:id)
  end

  def apply_single!(locked, original, decision, live_max_at)
    if changed_concurrently?(locked, original, decision, live_max_at)
      @counts[:skipped] += 1
      return
    end

    updates = build_resolution_updates(locked, decision)
    # Bypass callbacks so mass backlog cleanup never triggers webhooks, Sidekiq storms, activity spam, or ReportingEvent distortion.
    locked.update_columns(updates) # rubocop:disable Rails/SkipsModelValidations
    @counts[:resolved] += 1
    @counts[:unassigned] += 1 if updates.key?(:assignee_id)
    @counts[:display_ids] << locked.display_id
  end

  def changed_concurrently?(locked, original, decision, live_max_at)
    return true unless locked&.open?
    return true if metadata_changed_concurrently?(locked, original)
    return true if newer_timestamp?(locked.last_activity_at, original.last_activity_at)

    newer_timestamp?(live_max_at, decision.last_chat_message_at)
  end

  def metadata_changed_concurrently?(locked, original)
    locked.psr_funnel_stage_id.present? ||
      locked.assignee_id != original.assignee_id ||
      locked.cached_label_list != original.cached_label_list
  end

  def newer_timestamp?(current_time, previous_time)
    return false if current_time.nil?
    return true if previous_time.nil?

    current_time > previous_time
  end

  def build_resolution_updates(conversation, decision)
    unassigning = @config[:unassign] && conversation.assignee_id.present?
    updates = {
      status: Conversation.statuses.fetch('resolved'),
      waiting_since: nil,
      status_changed_at: decision.activity_at || conversation.last_activity_at || @applied_at,
      additional_attributes: stamped_additional_attributes(conversation, decision, unassigning)
    }
    updates[:assignee_id] = nil if unassigning
    updates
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
end
