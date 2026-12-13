class Psr::TravelDates::ContactUpdater
  META_KEY = 'psr_travel_dates_meta'.freeze
  SOURCES = %w[ai viari manual].freeze
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY
  DATE_KEYS = [START_KEY, END_KEY].freeze

  def initialize(contact)
    @contact = contact
  end

  def update(dates: {}, source: 'ai', force: false, clear_conflicting: false, **options)
    normalized_source = validate_source!(source)
    incoming, coherent = normalize_incoming(dates)
    return build_response(:invalid, reason: :incoherent_dates) unless coherent
    return build_response(:noop) if incoming.empty?

    request = {
      incoming: incoming,
      source: normalized_source,
      force: force,
      clear_conflicting: clear_conflicting,
      override_ai: options[:override_ai] == true,
      evidence: options[:evidence],
      interests: options[:interests]
    }
    @contact.with_lock { apply_locked_update(request) }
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

  def apply_locked_update(request)
    state = locked_contact_state
    conflicts = detect_conflicts(request, state)
    return state_response(:conflict, state, conflicts: conflicts, incoming: request[:incoming]) if conflicts.any?

    changes = request[:incoming].reject { |key, value| state[:existing][key] == value }
    return state_response(:unchanged, state) if changes.empty?

    cleared_keys = resolve_cleared_keys(state, changes, request)
    return state_response(:invalid, state, reason: :incoherent_dates) if cleared_keys.nil?

    persist_changes(state.merge(request, changes: changes, cleared_keys: cleared_keys))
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

  def detect_conflicts(request, state)
    return {} if request[:force]

    request[:incoming].each_with_object({}) do |(key, value), conflicts|
      current_value = state[:existing][key]
      next if current_value.blank? || current_value == value
      next if can_override_existing?(request, key, current_value, state[:meta])

      conflicts[key] = { existing: current_value, incoming: value }
    end
  end

  def can_override_existing?(request, key, current_value, meta)
    return false unless effective_source_for(key, current_value, meta) == 'ai'

    request[:source] == 'viari' || (request[:source] == 'ai' && request[:override_ai])
  end

  def effective_source_for(key, current_value, meta)
    recorded = meta.dig('recorded_dates', key)
    return 'manual' if recorded.blank? || Psr::TravelDates::DateNormalizer.format_viari(recorded) != current_value

    (meta.dig('field_sources', key) || meta['source']).to_s.presence || 'manual'
  end

  def resolve_cleared_keys(state, changes, request)
    existing = state[:existing]
    return [] if resulting_coherent?(existing, changes)
    return unless request[:clear_conflicting]

    candidates = DATE_KEYS.select { |key| !changes.key?(key) && existing[key].present? }
    candidates if can_clear_conflicting?(request, candidates, existing, state[:meta])
  end

  def can_clear_conflicting?(request, candidates, existing, meta)
    return true if request[:force]
    return false unless request[:source] == 'ai' && request[:override_ai]

    candidates.all? { |key| effective_source_for(key, existing[key], meta) == 'ai' }
  end

  def resulting_coherent?(existing, changes)
    merged = existing.merge(changes)
    Psr::TravelDates::DateNormalizer.coherent_pair?(merged[START_KEY], merged[END_KEY])
  end

  def persist_changes(options)
    new_custom = build_custom_attributes(options[:custom], options[:changes], options[:cleared_keys])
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

  def build_custom_attributes(current_custom, changes, cleared_keys)
    updated = current_custom.dup
    cleared_keys.each { |key| updated.delete(key) }
    changes.each do |key, iso_date|
      updated[key] = Psr::TravelDates::DateNormalizer.format_chatwoot(iso_date)
    end
    updated
  end

  def build_metadata(options)
    previous_meta = options[:meta]
    {
      'source' => options[:source],
      'recorded_dates' => build_recorded_dates(options),
      'field_sources' => build_field_sources(options),
      'updated_at' => Time.current.iso8601,
      'evidence' => options[:evidence].to_s.strip.presence || previous_meta['evidence'],
      'interests' => resolve_interests(options[:interests], previous_meta)
    }.compact
  end

  def build_recorded_dates(options)
    previous_recorded = options[:meta]['recorded_dates']
    recorded = previous_recorded.is_a?(Hash) ? previous_recorded.dup : {}
    DATE_KEYS.each { |key| update_recorded_key(recorded, key, options) }
    recorded
  end

  def update_recorded_key(recorded, key, options)
    if options[:changes].key?(key)
      recorded[key] = options[:changes][key]
    elsif options[:cleared_keys].include?(key) || options[:existing][key].blank?
      recorded.delete(key)
    end
  end

  def build_field_sources(options)
    DATE_KEYS.index_with { |key| resolve_field_source(key, options) }.compact
  end

  def resolve_field_source(key, options)
    return options[:source] if options[:changes].key?(key)
    return if options[:cleared_keys].include?(key) || options[:existing][key].blank?

    effective_source_for(key, options[:existing][key], options[:meta])
  end

  def resolve_interests(interests, previous_meta)
    return previous_meta['interests'] if interests.nil?

    Array(interests).filter_map { |item| item.to_s.strip.presence }.uniq(&:downcase)
  end

  def state_response(status, state, **extras)
    build_response(status, existing: state[:existing], custom_attributes: state[:custom], **extras)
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
