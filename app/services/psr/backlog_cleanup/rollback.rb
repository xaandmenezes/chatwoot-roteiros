require 'time'

class Psr::BacklogCleanup::Rollback
  BATCH_ID_ATTR = Psr::BacklogCleanup::Runner::BATCH_ID_ATTR
  METADATA_ATTR = Psr::BacklogCleanup::Runner::METADATA_ATTR
  CHUNK_SIZE = Psr::BacklogCleanup::Config::DEFAULT_CHUNK_SIZE
  WRITE_SLICE_SIZE = Psr::BacklogCleanup::Runner::WRITE_SLICE_SIZE

  Result = Struct.new(
    :dry_run, :account_id, :batch_id, :matched, :restored, :reassigned, :skipped_changed_after_cleanup,
    keyword_init: true
  )

  def initialize(account:, batch_id:, dry_run: true)
    @account = account
    @batch_id = batch_id.to_s.strip
    @dry_run = Psr::BacklogCleanup::Config.parse_boolean!(dry_run, 'dry_run')
  end

  def perform
    validate!
    @loader = Psr::BacklogCleanup::ChunkLoader.new(account: @account)
    @valid_user_ids = @account.account_users.pluck(:user_id).to_set
    @stats = { matched: 0, restored: 0, reassigned: 0, skipped_changed_after_cleanup: 0 }

    process_batch_chunks!
    Psr::BacklogCleanup::CacheInvalidator.invalidate!(@account) if !@dry_run && @stats[:restored].positive?
    build_result
  end

  private

  def validate!
    raise ArgumentError, 'account is required' unless @account.is_a?(Account)
    raise ArgumentError, 'batch_id is required' if @batch_id.blank?

    Psr::BacklogCleanup::Config.validate_batch_id!(@batch_id)
  end

  def process_batch_chunks!
    if @dry_run
      batch_conversations_scope.find_in_batches(batch_size: CHUNK_SIZE) { |chunk| inspect_chunk!(chunk) }
    else
      batch_conversations_scope.select(:id).find_in_batches(batch_size: CHUNK_SIZE) do |chunk|
        chunk.map(&:id).each_slice(WRITE_SLICE_SIZE) { |slice_ids| rollback_slice!(slice_ids) }
      end
    end
  end

  def batch_conversations_scope
    table = Conversation.arel_table
    batch_expr = Arel::Nodes::InfixOperation.new('->>', table[:additional_attributes], Arel::Nodes.build_quoted(BATCH_ID_ATTR))
    @account.conversations.where(batch_expr.eq(@batch_id))
  end

  def inspect_chunk!(chunk)
    latest_chat_by_conv = @loader.max_chat_timestamps(chunk.map(&:id))
    chunk.each { |conversation| inspect_single!(conversation, latest_chat_by_conv[conversation.id]) }
  end

  def inspect_single!(conversation, latest_chat_at)
    @stats[:matched] += 1
    meta = metadata_for(conversation)
    if changed_after_cleanup?(conversation, meta, latest_chat_at)
      @stats[:skipped_changed_after_cleanup] += 1
    else
      @stats[:restored] += 1
      @stats[:reassigned] += 1 if restore_assignee_id(meta).present?
    end
  end

  def rollback_slice!(slice_ids)
    ActiveRecord::Base.transaction do
      locked_convs = @account.conversations.where(id: slice_ids).order(:id).lock.to_a
      latest_chat_by_conv = @loader.max_chat_timestamps(locked_convs.map(&:id))
      locked_convs.each { |conversation| rollback_single!(conversation, latest_chat_by_conv[conversation.id]) }
    end
  end

  def rollback_single!(conversation, latest_chat_at)
    @stats[:matched] += 1
    meta = metadata_for(conversation)
    if changed_after_cleanup?(conversation, meta, latest_chat_at)
      @stats[:skipped_changed_after_cleanup] += 1
      return
    end

    updates = build_restore_updates(conversation, meta)
    # Bypass callbacks so batch rollback restores exact pre-cleanup state silently without triggering webhooks or jobs.
    conversation.update_columns(updates) # rubocop:disable Rails/SkipsModelValidations
    @stats[:restored] += 1
    @stats[:reassigned] += 1 if updates[:assignee_id].present?
  end

  def metadata_for(conversation)
    attrs = conversation.additional_attributes
    meta = attrs.is_a?(Hash) ? attrs[METADATA_ATTR] : nil
    meta.is_a?(Hash) ? meta : {}
  end

  def changed_after_cleanup?(conversation, meta, latest_chat_at)
    return true unless valid_rollback_target?(conversation, meta)
    return true if triaged_after_cleanup?(conversation, meta)

    newer_chat_after_cleanup?(meta, latest_chat_at) || activity_bumped_after_cleanup?(conversation, meta)
  end

  def valid_rollback_target?(conversation, meta)
    previous_status = meta['previous_status'].presence || 'open'
    conversation.resolved? &&
      meta['batch_id'] == @batch_id &&
      parse_timestamp(meta['cleaned_at']).present? &&
      Conversation.statuses.key?(previous_status)
  end

  def triaged_after_cleanup?(conversation, meta)
    expected_assignee_id = meta['unassigned'] == true ? nil : parse_optional_int(meta['previous_assignee_id'])
    conversation.assignee_id != expected_assignee_id || conversation.psr_funnel_stage_id.present?
  end

  def newer_chat_after_cleanup?(meta, latest_chat_at)
    cleaned_at = parse_timestamp(meta['cleaned_at'])
    latest_chat_at.present? && cleaned_at.present? && latest_chat_at > cleaned_at
  end

  def activity_bumped_after_cleanup?(conversation, meta)
    prev_activity = parse_timestamp(meta['previous_last_activity_at'])
    prev_activity.present? && conversation.last_activity_at.present? && conversation.last_activity_at > prev_activity
  end

  def build_restore_updates(conversation, meta)
    previous_status = meta['previous_status'].presence || 'open'
    updates = {
      status: Conversation.statuses.fetch(previous_status),
      waiting_since: parse_timestamp(meta['previous_waiting_since']),
      status_changed_at: parse_timestamp(meta['previous_status_changed_at']),
      additional_attributes: cleaned_additional_attributes(conversation)
    }
    assignee_id = restore_assignee_id(meta)
    updates[:assignee_id] = assignee_id if assignee_id.present?
    updates
  end

  def restore_assignee_id(meta)
    return unless should_restore_assignee?(meta)

    assignee_id = parse_optional_int(meta['previous_assignee_id'])
    assignee_id if assignee_id && @valid_user_ids.include?(assignee_id)
  end

  def should_restore_assignee?(meta)
    return meta['unassigned'] == true if meta.key?('unassigned')

    meta['previous_assignee_id'].present?
  end

  def parse_optional_int(value)
    return if value.nil?

    Integer(value.to_s, 10, exception: false)
  end

  def cleaned_additional_attributes(conversation)
    attrs = conversation.additional_attributes.is_a?(Hash) ? conversation.additional_attributes.deep_dup : {}
    attrs.delete(BATCH_ID_ATTR)
    attrs.delete(METADATA_ATTR)
    attrs
  end

  def parse_timestamp(value)
    return if value.blank?

    Time.iso8601(value.to_s).utc
  rescue ArgumentError
    nil
  end

  def build_result
    Result.new(
      dry_run: @dry_run, account_id: @account.id, batch_id: @batch_id,
      matched: @stats[:matched], restored: @stats[:restored],
      reassigned: @stats[:reassigned],
      skipped_changed_after_cleanup: @stats[:skipped_changed_after_cleanup]
    )
  end
end
