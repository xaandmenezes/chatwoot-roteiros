class Psr::StructuredAttributionService
  Result = Data.define(:status, :attribution, :reason)

  TIME_FIELDS = %i[clicked_at message_at first_touch_at].freeze
  STRING_FIELDS = %i[
    origin_channel origin_label route_name route_slug ref_code
    utm_source utm_medium utm_campaign campaign_label utm_content content_label
    passeio travel_month landing_path referrer ad_id ctwa_clid ad_url ad_title
    first_touch_source first_touch_medium first_touch_campaign first_touch_referrer
    first_touch_landing_path
  ].freeze
  ALLOWED_FIELDS = (STRING_FIELDS + TIME_FIELDS + %i[sticky_hit click_to_message_seconds evidence]).freeze
  RESETTABLE_FIELDS = (ALLOWED_FIELDS - %i[travel_month evidence]).freeze
  MAX_STRING_LENGTH = 500

  def self.call(**)
    new(**).call
  end

  def initialize(conversation:, resolution_method:, attributes: {}, **options)
    @conversation = conversation
    @resolution_method = resolution_method.to_s
    @confidence = options[:confidence] || Psr::ConversationAttribution::CONFIDENCE_BY_METHOD.fetch(@resolution_method)
    @attributes = (attributes || {}).symbolize_keys.slice(*ALLOWED_FIELDS)
    @allow_same_tier_update = options.fetch(:allow_same_tier_update, false)
    @on_mutated = options[:on_mutated]
  end

  def call
    return Result.new(status: :skipped, attribution: nil, reason: :missing_conversation) unless @conversation&.persisted?

    result = with_locked_conversation do |locked|
      locked.association(:psr_conversation_attribution).reload
      apply_under_lock(locked)
    end
    @conversation.association(:psr_conversation_attribution).reset
    result
  rescue ActiveRecord::RecordNotUnique
    @conversation.association(:psr_conversation_attribution).reload
    existing = @conversation.psr_conversation_attribution
    Result.new(status: :preserved, attribution: existing, reason: :concurrent_attribution_recorded)
  end

  private

  def with_locked_conversation
    if @conversation.changed?
      Conversation.transaction { yield Conversation.lock.find(@conversation.id) }
    else
      @conversation.with_lock { yield @conversation }
    end
  end

  def apply_under_lock(conversation)
    existing = conversation.psr_conversation_attribution
    return create_attribution(conversation) if existing.nil?

    same_method = existing.resolution_method == @resolution_method
    if !same_method && @confidence < existing.confidence
      return Result.new(status: :preserved, attribution: existing, reason: :higher_confidence_exists)
    end

    if same_method || @confidence == existing.confidence
      return Result.new(status: :preserved, attribution: existing, reason: :equal_confidence_preserved) unless @allow_same_tier_update

      return update_existing_attribution(conversation, existing, same_tier: true)
    end

    update_existing_attribution(conversation, existing, same_tier: false)
  end

  def create_attribution(conversation)
    record = conversation.create_psr_conversation_attribution!(build_create_attributes)
    @on_mutated&.call(conversation: conversation, previous_attributes: nil)
    Result.new(status: :attributed, attribution: record, reason: :attributed)
  end

  def update_existing_attribution(conversation, existing, same_tier:)
    previous = existing.attributes.deep_dup if @on_mutated
    attrs = same_tier ? build_same_tier_attributes(existing) : build_upgrade_attributes(existing)
    existing.update!(attrs)
    @on_mutated&.call(conversation: conversation, previous_attributes: previous)
    status = same_tier ? :updated : :upgraded
    Result.new(status: status, attribution: existing, reason: status)
  end

  def build_create_attributes
    normalized = normalize_attributes(@attributes)
    derive_computed_fields!(normalized)
    normalized.merge(
      account_id: @conversation.account_id,
      contact_id: @conversation.contact_id,
      resolution_method: @resolution_method,
      confidence: @confidence,
      sticky_hit: normalized.fetch(:sticky_hit, false),
      evidence: normalized.fetch(:evidence, {})
    )
  end

  def build_upgrade_attributes(existing)
    base = RESETTABLE_FIELDS.index_with { nil }.merge(
      sticky_hit: false,
      travel_month: existing.travel_month
    )
    merged = base.merge(normalize_attributes(@attributes))
    merged[:evidence] = merged[:evidence] || {}
    derive_computed_fields!(merged)
    merged.merge(
      account_id: @conversation.account_id,
      contact_id: @conversation.contact_id,
      resolution_method: @resolution_method,
      confidence: @confidence
    )
  end

  def build_same_tier_attributes(existing)
    merged = existing.attributes.symbolize_keys.slice(*ALLOWED_FIELDS)
    incoming = normalize_attributes(@attributes)
    merge_incoming_attributes!(merged, existing, incoming)
    merged[:sticky_hit] = existing.sticky_hit || incoming[:sticky_hit] == true
    derive_computed_fields!(merged, force_labels: true)
    merged.merge(contact_id: @conversation.contact_id || existing.contact_id, confidence: @confidence)
  end

  def merge_incoming_attributes!(merged, existing, incoming)
    incoming.each do |key, value|
      next if value.nil? && key != :sticky_hit

      merged[key] = key == :evidence ? (existing.evidence || {}).merge(value) : value
    end
  end

  def normalize_attributes(raw_attrs)
    raw_attrs.each_with_object({}) { |(key, value), acc| acc[key] = normalize_field(key, value) }
  end

  def normalize_field(key, value)
    if STRING_FIELDS.include?(key)
      truncate_string(value)
    elsif TIME_FIELDS.include?(key)
      parse_time(value)
    elsif key == :sticky_hit
      ActiveModel::Type::Boolean.new.cast(value) || false
    elsif key == :evidence
      value.is_a?(Hash) ? value.deep_stringify_keys : {}
    else
      value
    end
  end

  def derive_computed_fields!(attrs, force_labels: false)
    attrs[:campaign_label] = derive_campaign_label(attrs, force_labels)
    attrs[:content_label] = derive_content_label(attrs, force_labels)
    attrs[:origin_label] = derive_origin_label(attrs, force_labels)
    attrs[:click_to_message_seconds] ||= compute_click_to_message_seconds(attrs[:clicked_at], attrs[:message_at])
  end

  def derive_campaign_label(attrs, force_labels)
    return attrs[:campaign_label] if !force_labels && attrs[:campaign_label].present?
    return @attributes[:campaign_label] if @attributes[:campaign_label].present?

    Psr::AttributionLabels.friendly_campaign_label(attrs[:utm_campaign])
  end

  def derive_content_label(attrs, force_labels)
    return attrs[:content_label] if !force_labels && attrs[:content_label].present?
    return @attributes[:content_label] if @attributes[:content_label].present?

    Psr::AttributionLabels.friendly_content_label(attrs[:utm_content])
  end

  def derive_origin_label(attrs, force_labels)
    return attrs[:origin_label] if !force_labels && attrs[:origin_label].present?
    return @attributes[:origin_label] if @attributes[:origin_label].present?

    Psr::AttributionLabels.origin_label_for(
      source: attrs[:utm_source],
      medium: attrs[:utm_medium],
      route_name: attrs[:route_name],
      origin_channel: attrs[:origin_channel]
    )
  end

  def compute_click_to_message_seconds(clicked_at, message_at)
    return nil if clicked_at.blank? || message_at.blank?

    delta = (message_at.to_time - clicked_at.to_time).to_i
    delta >= 0 ? delta : nil
  end

  def truncate_string(value)
    return nil if value.blank?

    value.to_s.strip.first(MAX_STRING_LENGTH).presence
  end

  def parse_time(value)
    return nil if value.blank?
    return value.in_time_zone if value.respond_to?(:in_time_zone)

    Time.zone.parse(value.to_s)
  rescue ArgumentError, TypeError
    nil
  end
end
