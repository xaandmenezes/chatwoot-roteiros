class Psr::BackfillTrackEnrichmentJob < ApplicationJob
  queue_as :low

  def perform(days_back = 30)
    return unless ENV['PSR_ATTRIBUTION_ENABLED'] == 'true'

    processed = 0
    enqueued = 0
    conversations = Conversation.where(created_at: days_back.to_i.days.ago..).select(:id, :contact_id, :custom_attributes)
    conversations.find_each(batch_size: 200) do |conversation|
      processed += 1
      enqueued += enqueue_conversation(conversation)
    end
    Rails.logger.info("PSR track backfill processed=#{processed} enqueued=#{enqueued}")
  end

  private

  def enqueue_conversation(conversation)
    return 0 if conversation.contact_id.nil?

    attributes = conversation.custom_attributes || {}
    ref_code = attributes['session_ref_code']
    meta = meta_attribution?(attributes)
    return 0 unless ref_code.present? || meta
    return 0 unless Redis::Alfred.set("PSR_BACKFILL_TOUCH:#{conversation.id}", true, nx: true, ex: 1.day.to_i)

    enqueue_jobs(conversation, attributes, ref_code, meta)
  rescue StandardError => e
    Redis::Alfred.delete("PSR_BACKFILL_TOUCH:#{conversation.id}")
    Rails.logger.warn("PSR track backfill conversation=#{conversation.id} failed (#{e.class}: #{e.message})")
    0
  end

  def meta_attribution?(attributes)
    attributes['session_origin_channel'] == 'meta_ads' &&
      (attributes['session_ad_id'].present? || attributes['session_ctwa_clid'].present?)
  end

  def enqueue_jobs(conversation, attributes, ref_code, meta)
    count = 0
    if ref_code.present?
      Psr::EnrichRefCodeJob.perform_later(conversation.contact_id, conversation.id, ref_code)
      count += 1
    end
    if meta
      attribution = { 'ad_id' => attributes['session_ad_id'], 'ctwa_clid' => attributes['session_ctwa_clid'] }
      Ryze::EnrichAdOriginJob.perform_later(conversation.contact_id, conversation.id, attribution)
      count += 1
    end
    count
  end
end
