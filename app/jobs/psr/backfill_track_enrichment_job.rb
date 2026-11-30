class Psr::BackfillTrackEnrichmentJob < ApplicationJob
  queue_as :low

  DEFAULT_DAYS_BACK = 30
  DEFAULT_MAX_CONVERSATIONS = 500
  BATCH_SIZE = 200

  # `account_id` is required; the rake task resolves it from ACCOUNT_ID when it is omitted.
  # `since` is the `created_at` cursor logged by a previous capped run.
  def perform(account_id, days_back = DEFAULT_DAYS_BACK, max_conversations = DEFAULT_MAX_CONVERSATIONS, since = nil)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    account = Psr::AccountResolver.resolve!(account_id)
    window = backfill_window(days_back, since)
    @max_conversations = positive_integer(max_conversations, DEFAULT_MAX_CONVERSATIONS)
    @enqueued = 0
    @capped = false
    @last_enqueued_at = nil

    each_conversation(account, window) do |conversation|
      next unless enqueue_conversation(conversation)

      @enqueued += 1
      @last_enqueued_at = conversation.created_at
      if @enqueued >= @max_conversations
        @capped = true
        break
      end
    end

    log_summary(account)
  end

  private

  def backfill_window(days_back, since)
    return parse_cursor(since)..Time.zone.now if since.present?

    positive_integer(days_back, DEFAULT_DAYS_BACK).days.ago..
  end

  # Walks the account conversations oldest first in fixed-size batches. Keyset batching keeps the
  # `created_at` ordering that the resumption cursor needs, unlike `find_each`/`in_batches`,
  # which order by primary key.
  def each_conversation(account, window)
    cursor = nil
    loop do
      batch = batch_scope(account, window, cursor).to_a
      break if batch.empty?

      batch.each do |conversation|
        next if @capped

        yield conversation
      end
      break if @capped

      cursor = batch.last
    end
  end

  def batch_scope(account, window, cursor)
    scope = account.conversations
                   .where(created_at: window)
                   .select(:id, :contact_id, :custom_attributes, :additional_attributes, :created_at)
                   .order(:created_at, :id)
                   .limit(BATCH_SIZE)
    return scope if cursor.nil?

    created_at = Conversation.arel_table[:created_at]
    id = Conversation.arel_table[:id]
    scope.where(created_at.gt(cursor.created_at).or(created_at.eq(cursor.created_at).and(id.gt(cursor.id))))
  end

  def enqueue_conversation(conversation)
    return false if conversation.contact_id.nil?

    attributes = conversation.custom_attributes || {}
    ref_code = attributes['session_ref_code']
    ad_url = referral_ad_url(conversation)
    meta = meta_attribution?(attributes, ad_url)
    return false unless ref_code.present? || meta
    return false unless acquire_backfill_lock?(conversation.id)

    enqueue_jobs(conversation, attributes, ref_code, meta, ad_url)
    true
  rescue StandardError => e
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{conversation.id}")
    Rails.logger.warn("PSR track backfill conversation=#{conversation.id} failed (#{e.class}: #{e.message})")
    false
  end

  def referral_ad_url(conversation)
    referral = conversation.additional_attributes&.[]('referral')
    referral['source_url'].presence if referral.is_a?(Hash)
  end

  def acquire_backfill_lock?(conversation_id)
    Redis::Alfred.set("PSR_BACKFILL_TOUCH:#{conversation_id}", true, nx: true, ex: 1.day.to_i)
  end

  def meta_attribution?(attributes, ad_url = nil)
    attributes['session_origin_channel'] == 'meta_ads' &&
      (attributes['session_ad_id'].present? || ad_url.present?)
  end

  def enqueue_jobs(conversation, attributes, ref_code, meta, ad_url = nil)
    Psr::EnrichRefCodeJob.perform_later(conversation.contact_id, conversation.id, ref_code) if ref_code.present?
    return unless meta

    attribution = {
      'ad_id' => attributes['session_ad_id'],
      'ad_url' => ad_url,
      'ctwa_clid' => attributes['session_ctwa_clid']
    }.compact_blank
    Ryze::EnrichAdOriginJob.perform_later(conversation.contact_id, conversation.id, attribution)
  end

  def log_summary(account)
    message = "PSR track backfill account=#{account.id} enqueued=#{@enqueued} max=#{@max_conversations}"
    if @capped && @last_enqueued_at
      message += " capped=true stopped_at=#{@last_enqueued_at.iso8601(6)}"
      message += ' rerun_with "psr:backfill_track_enrichment[<account_id>,<days>,<max>,<stopped_at>]"'
    end
    Rails.logger.info(message)
  end

  def positive_integer(value, fallback)
    parsed = value.to_i
    parsed.positive? ? parsed : fallback
  end

  def parse_cursor(value)
    Time.iso8601(value.to_s)
  rescue ArgumentError
    raise ArgumentError, "Cursor inválido (#{value.inspect}); use o stopped_at ISO-8601 registrado no log da execução anterior."
  end
end
