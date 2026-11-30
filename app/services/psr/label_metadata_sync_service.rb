class Psr::LabelMetadataSyncService
  def self.call(conversation:)
    new(conversation).call
  end

  def initialize(conversation)
    @conversation = conversation
  end

  def call
    return unless eligible_conversation?

    normalized_labels = normalize_labels(@conversation.label_list)
    return if normalized_labels.empty?

    mappings = active_mappings_for(normalized_labels)
    apply_metadata_mappings(mappings)
    enqueue_origin_attribution_if_needed(mappings)
  end

  private

  def eligible_conversation?
    @conversation&.persisted? && !Psr::MessageEligibility.group_conversation?(@conversation)
  end

  def normalize_labels(labels)
    Array(labels).map { |label| label.to_s.strip.downcase }.compact_blank.uniq
  end

  def active_mappings_for(normalized_labels)
    @conversation.account.psr_label_mappings.active
                 .where(label_title: normalized_labels)
                 .order(priority: :asc, id: :asc)
                 .to_a
  end

  def apply_metadata_mappings(mappings)
    passeio_mapping = mappings.find { |mapping| mapping.mapping_type == 'passeio' }
    travel_month_mapping = mappings.find { |mapping| mapping.mapping_type == 'travel_month' }
    return unless passeio_mapping || travel_month_mapping

    with_locked_conversation do |locked|
      attribution = locked.reload_psr_conversation_attribution
      next unless attribution

      updates = build_metadata_updates(attribution, passeio_mapping, travel_month_mapping)
      attribution.update!(updates) if updates.any?
    end
    @conversation.association(:psr_conversation_attribution).reset
  end

  def build_metadata_updates(attribution, passeio_mapping, travel_month_mapping)
    updates = {}
    updates[:passeio] = passeio_mapping.canonical_value if passeio_mapping && attribution.passeio != passeio_mapping.canonical_value
    if travel_month_mapping && attribution.travel_month != travel_month_mapping.canonical_value
      updates[:travel_month] = travel_month_mapping.canonical_value
    end
    updates
  end

  def enqueue_origin_attribution_if_needed(mappings)
    return if @conversation.reload_psr_conversation_attribution.present?
    return unless origin_mapping_matched?(mappings)

    Psr::ApplyTagAttributionJob.perform_later(@conversation.id)
  rescue ActiveJob::EnqueueError => e
    Rails.logger.warn("PSR tag attribution could not be queued (#{e.class})")
  end

  def origin_mapping_matched?(mappings)
    mappings.any? { |mapping| mapping.mapping_type == 'origin' } ||
      Psr::TagOriginResolver.resolve(@conversation.label_list, account: @conversation.account).present?
  end

  def with_locked_conversation
    if @conversation.changed?
      Conversation.transaction { yield Conversation.lock.find(@conversation.id) }
    else
      @conversation.with_lock { yield @conversation }
    end
  end
end
