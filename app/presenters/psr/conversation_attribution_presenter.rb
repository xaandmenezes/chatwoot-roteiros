class Psr::ConversationAttributionPresenter
  def initialize(conversation)
    @conversation = conversation
    @attribution = conversation.psr_conversation_attribution
  end

  def as_json(*)
    {
      attribution: attribution_payload,
      journey: Psr::ConversationJourneyBuilder.new(@conversation, @attribution, touch_notes).build,
      touches: touches_payload
    }
  end

  private

  def attribution_payload
    return nil unless @attribution

    core_attribution_fields
      .merge(utm_and_ad_fields)
      .merge(timing_fields)
      .merge(first_touch: first_touch_payload)
  end

  def core_attribution_fields
    {
      id: @attribution.id,
      resolution_method: @attribution.resolution_method,
      confidence: @attribution.confidence,
      origin_channel: @attribution.origin_channel,
      origin_label: @attribution.origin_label,
      route_name: @attribution.route_name,
      route_slug: @attribution.route_slug,
      ref_code: @attribution.ref_code,
      ref_code_verified: @attribution.evidence&.[]('ref_code_verified')
    }
  end

  def utm_and_ad_fields
    {
      utm_source: @attribution.utm_source,
      utm_medium: @attribution.utm_medium,
      utm_campaign: @attribution.utm_campaign,
      campaign_label: @attribution.campaign_label,
      utm_content: @attribution.utm_content,
      content_label: @attribution.content_label,
      passeio: @attribution.passeio,
      travel_month: @attribution.travel_month,
      landing_path: @attribution.landing_path,
      referrer: @attribution.referrer,
      ad_id: @attribution.ad_id,
      ctwa_clid: @attribution.ctwa_clid,
      ad_url: @attribution.ad_url,
      ad_title: @attribution.ad_title
    }
  end

  def timing_fields
    {
      sticky_hit: @attribution.sticky_hit,
      clicked_at: @attribution.clicked_at&.iso8601,
      message_at: @attribution.message_at&.iso8601,
      click_to_message_seconds: @attribution.click_to_message_seconds
    }
  end

  def first_touch_payload
    {
      origin_label: resolved_first_touch_origin,
      source: @attribution.first_touch_source,
      medium: @attribution.first_touch_medium,
      campaign: @attribution.first_touch_campaign,
      campaign_label: Psr::AttributionLabels.friendly_campaign_label(@attribution.first_touch_campaign),
      referrer: @attribution.first_touch_referrer,
      landing_path: @attribution.first_touch_landing_path,
      at: @attribution.first_touch_at&.iso8601
    }
  end

  def resolved_first_touch_origin
    @attribution.evidence&.[]('first_touch_origin').to_s.strip.presence ||
      Psr::ClickOriginResolver.resolve_first_touch(
        source: @attribution.first_touch_source,
        medium: @attribution.first_touch_medium,
        referrer: @attribution.first_touch_referrer,
        landing_path: @attribution.first_touch_landing_path
      )
  end

  def touches_payload
    touch_notes.map do |note|
      {
        id: note.id,
        content: note.content,
        created_at: note.created_at&.iso8601
      }
    end
  end

  def touch_notes
    @touch_notes ||= fetch_touch_notes
  end

  def fetch_touch_notes
    contact = @conversation.contact
    return [] unless contact

    contact.notes
           .where(account_id: @conversation.account_id)
           .where(Note.arel_table[:content].matches('%[psr:%]%'))
           .order(created_at: :asc, id: :asc)
           .select { |note| note.content.match?(/\[psr:[a-z0-9]+\]/i) }
  end
end
