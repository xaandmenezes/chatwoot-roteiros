class Psr::ConversationJourneyBuilder
  KIND_ORDER = {
    'first_touch' => 0,
    'click' => 1,
    'whatsapp_entry' => 2,
    'touch' => 3,
    'stage_transition' => 4
  }.freeze

  def initialize(conversation, attribution, touch_notes)
    @conversation = conversation
    @attribution = attribution
    @touch_notes = touch_notes
  end

  def build
    steps = []
    if @attribution
      steps << first_touch_step
      steps << click_step
      steps << whatsapp_entry_step
    end
    steps.concat(touch_steps)
    steps.concat(stage_transition_steps)
    sort_steps(steps.compact)
  end

  private

  def first_touch_step
    return nil unless first_touch_present?

    label = @attribution.evidence&.[]('first_touch_origin').to_s.strip.presence ||
            Psr::ClickOriginResolver.resolve_first_touch(
              source: @attribution.first_touch_source,
              medium: @attribution.first_touch_medium,
              referrer: @attribution.first_touch_referrer,
              landing_path: @attribution.first_touch_landing_path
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
    @touch_notes.map do |note|
      cleaned = note.content.sub(/\s*\[psr:[^\]]+\]\s*\z/i, '').strip
      {
        kind: 'touch',
        label: I18n.t('psr.attribution.journey.touch'),
        detail: cleaned,
        at: note.created_at&.iso8601
      }
    end
  end

  def stage_transition_steps
    @conversation.psr_stage_transitions.includes(:stage).order(entered_at: :asc, id: :asc).map do |transition|
      {
        kind: 'stage_transition',
        label: transition.stage&.name.presence || I18n.t('psr.attribution.journey.stage_transition'),
        detail: stage_transition_detail(transition),
        at: transition.entered_at&.iso8601
      }
    end
  end

  def stage_transition_detail(transition)
    source_label = I18n.t(
      "psr.attribution.journey.stage_sources.#{transition.source}",
      default: transition.source.to_s
    )
    [source_label, transition.trigger_label].compact_blank.uniq.join(' · ').presence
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
end
