class Psr::TravelDates::ContactUpdater
  META_KEY = 'psr_travel_dates_meta'.freeze
  SOURCES = %w[ai viari manual].freeze
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY
  DATE_KEYS = [START_KEY, END_KEY].freeze

  def initialize(contact)
    @contact = contact
  end

  def update(dates: {}, source: 'ai', force: false, evidence: nil, interests: nil)
    normalized_source = validate_source!(source)
    incoming, coherent = normalize_incoming(dates)
    return build_response(:invalid, reason: :incoherent_dates) unless coherent
    return build_response(:noop) if incoming.empty?

    @contact.with_lock do
      apply_locked_update(
        incoming: incoming,
        source: normalized_source,
        force: force,
        evidence: evidence,
        interests: interests
      )
    end
  end

  private

  def validate_source!(source)
    normalized = source.to_s
    raise ArgumentError, "Invalid travel dates source: #{normalized}" unless SOURCES.include?(normalized)

    normalized
  end

  def normalize_incoming(raw_dates)
    hash = raw_dates.is_a?(Hash) ? raw_dates.stringify_keys : {}
    normalized = Psr::TravelDates::DateNormalizer.normalize_pair(
      data_de_chegada: hash[START_KEY],
      fim_da_viagem: hash[END_KEY]
    )
    return [{}, false] unless normalized[:coherent]

    dates = {
      START_KEY => normalized[:data_de_chegada]&.iso8601,
      END_KEY => normalized[:fim_da_viagem]&.iso8601
    }.compact
    [dates, true]
  end

  def apply_locked_update(incoming:, source:, force:, evidence:, interests:)
    state = locked_contact_state
    conflicts = detect_conflicts(incoming, state[:existing], state[:meta], source: source, force: force)
    if conflicts.any?
      return build_response(:conflict, conflicts: conflicts, incoming: incoming, existing: state[:existing], custom_attributes: state[:custom])
    end

    changes = incoming.reject { |key, value| state[:existing][key] == value }
    return build_response(:unchanged, existing: state[:existing], custom_attributes: state[:custom]) if changes.empty?
    unless resulting_coherent?(state[:existing], changes)
      return build_response(:invalid, reason: :incoherent_dates, existing: state[:existing], custom_attributes: state[:custom])
    end

    persist_changes(state.merge(changes: changes, source: source, evidence: evidence, interests: interests))
  end

  def locked_contact_state
    current_additional = (@contact.additional_attributes || {}).deep_dup
    meta = current_additional[META_KEY].is_a?(Hash) ? current_additional[META_KEY] : {}
    {
      custom: (@contact.custom_attributes || {}).dup,
      additional: current_additional,
      meta: meta,
      existing: Psr::TravelDates::DateNormalizer.contact_dates(@contact)
    }
  end

  def detect_conflicts(incoming, existing, meta, source:, force:)
    return {} if force

    incoming.each_with_object({}) do |(key, value), conflicts|
      current_value = existing[key]
      next if current_value.blank? || current_value == value
      next if source == 'viari' && effective_source_for(key, current_value, meta) == 'ai'

      conflicts[key] = { existing: current_value, incoming: value }
    end
  end

  def effective_source_for(key, current_value, meta)
    recorded = meta.dig('recorded_dates', key)
    return 'manual' if recorded.blank? || Psr::TravelDates::DateNormalizer.format_viari(recorded) != current_value

    (meta.dig('field_sources', key) || meta['source']).to_s.presence || 'manual'
  end

  def resulting_coherent?(existing, changes)
    merged = existing.merge(changes)
    Psr::TravelDates::DateNormalizer.coherent_pair?(merged[START_KEY], merged[END_KEY])
  end

  def persist_changes(options)
    new_custom = build_custom_attributes(options[:custom], options[:changes])
    new_meta = build_metadata(options)
    new_additional = options[:additional].merge(META_KEY => new_meta)

    @contact.update!(custom_attributes: new_custom, additional_attributes: new_additional)

    {
      status: :updated,
      applied: options[:changes],
      existing: options[:existing],
      custom_attributes: @contact.custom_attributes,
      meta: new_meta
    }
  end

  def build_custom_attributes(current_custom, changes)
    updated = current_custom.dup
    changes.each do |key, iso_date|
      updated[key] = Psr::TravelDates::DateNormalizer.format_chatwoot(iso_date)
    end
    updated
  end

  def build_metadata(options)
    existing = options[:existing]
    changes = options[:changes]
    previous_meta = options[:meta]
    source = options[:source]

    {
      'source' => source,
      'recorded_dates' => build_recorded_dates(existing, changes, previous_meta),
      'field_sources' => build_field_sources(existing, changes, previous_meta, source),
      'updated_at' => Time.current.iso8601,
      'evidence' => options[:evidence].to_s.strip.presence || previous_meta['evidence'],
      'interests' => resolve_interests(options[:interests], previous_meta)
    }.compact
  end

  def build_recorded_dates(existing, changes, previous_meta)
    recorded = (previous_meta['recorded_dates'].is_a?(Hash) ? previous_meta['recorded_dates'].dup : {})
    DATE_KEYS.each do |key|
      if changes.key?(key)
        recorded[key] = changes[key]
      elsif existing[key].blank?
        recorded.delete(key)
      end
    end
    recorded
  end

  def build_field_sources(existing, changes, previous_meta, source)
    sources = DATE_KEYS.index_with do |key|
      if changes.key?(key)
        source
      elsif existing[key].present?
        effective_source_for(key, existing[key], previous_meta)
      end
    end
    sources.compact
  end

  def resolve_interests(interests, previous_meta)
    return previous_meta['interests'] if interests.nil?

    Array(interests).filter_map { |item| item.to_s.strip.presence }.uniq(&:downcase)
  end

  def build_response(status, existing: nil, custom_attributes: nil, **extras)
    {
      status: status,
      applied: {},
      existing: existing || Psr::TravelDates::DateNormalizer.contact_dates(@contact),
      custom_attributes: custom_attributes || @contact.custom_attributes || {}
    }.merge(extras)
  end
end
