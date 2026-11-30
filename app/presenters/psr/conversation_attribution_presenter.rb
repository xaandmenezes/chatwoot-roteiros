class Psr::ConversationAttributionPresenter
  KIND_ORDER = {
    'first_touch' => 0,
    'click' => 1,
    'whatsapp_entry' => 2,
    'touch' => 3
  }.freeze

  def initialize(conversation)
    @conversation = conversation
    @attribution = conversation.psr_conversation_attribution
  end

  def as_json(*)
    {
      attribution: attribution_payload,
      journey: journey_steps,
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
      ref_code: @attribution.ref_code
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
      source: @attribution.first_touch_source,
      medium: @attribution.first_touch_medium,
      campaign: @attribution.first_touch_campaign,
      campaign_label: Psr::AttributionLabels.friendly_campaign_label(@attribution.first_touch_campaign),
      referrer: @attribution.first_touch_referrer,
      landing_path: @attribution.first_touch_landing_path,
      at: @attribution.first_touch_at&.iso8601
    }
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

  def journey_steps
    steps = []
    if @attribution
      steps << first_touch_step
      steps << click_step
      steps << whatsapp_entry_step
    end
    steps.concat(touch_steps)
    sort_steps(steps.compact)
  end

  def first_touch_step
    return nil unless first_touch_present?

    label = Psr::AttributionLabels.origin_label_for(
      source: @attribution.first_touch_source,
      medium: @attribution.first_touch_medium
    ) || @attribution.first_touch_referrer.presence || I18n.t('psr.attribution.journey.first_touch')

    detail = [
      Psr::AttributionLabels.friendly_campaign_label(@attribution.first_touch_campaign),
      @attribution.first_touch_landing_path,
      @attribution.first_touch_referrer
    ].compact_blank.uniq.join(' · ').presence

    { kind: 'first_touch', label: label, detail: detail, at: @attribution.first_touch_at&.iso8601 }
  end

  def first_touch_present?
    [
      @attribution.first_touch_at,
      @attribution.first_touch_source,
      @attribution.first_touch_referrer,
      @attribution.first_touch_landing_path,
      @attribution.first_touch_campaign
    ].any?(&:present?)
  end

  def click_step
    return nil unless click_present?

    label = @attribution.origin_label.presence || @attribution.route_name.presence || I18n.t('psr.attribution.journey.click')
    ref_tag = @attribution.ref_code.present? ? "ref: #{@attribution.ref_code}" : nil
    detail = [@attribution.route_name, ref_tag, @attribution.landing_path].compact_blank.uniq.join(' · ').presence

    { kind: 'click', label: label, detail: detail, at: @attribution.clicked_at&.iso8601 }
  end

  def click_present?
    [@attribution.clicked_at, @attribution.ref_code, @attribution.route_name, @attribution.landing_path].any?(&:present?)
  end

  def whatsapp_entry_step
    detail = [@attribution.origin_label, @attribution.campaign_label, @attribution.passeio].compact_blank.uniq.join(' · ').presence
    entry_time = @attribution.message_at || @conversation.created_at

    {
      kind: 'whatsapp_entry',
      label: I18n.t('psr.attribution.journey.whatsapp_entry'),
      detail: detail,
      at: entry_time&.iso8601
    }
  end

  def touch_steps
    touch_notes.map do |note|
      cleaned = note.content.sub(/\s*\[psr:[^\]]+\]\s*\z/i, '').strip
      {
        kind: 'touch',
        label: I18n.t('psr.attribution.journey.touch'),
        detail: cleaned,
        at: note.created_at&.iso8601
      }
    end
  end

  def sort_steps(steps)
    steps.sort_by do |step|
      [parse_iso_time(step[:at]) || Time.zone.at(0), KIND_ORDER.fetch(step[:kind], 9)]
    end
  end

  def parse_iso_time(value)
    return nil if value.blank?

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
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
