class Psr::TravelDates::PendingSuggestionStore
  ATTR_KEY = 'psr_travel_dates_pending_suggestion'.freeze
  SOURCE = 'auto_reschedule'.freeze
  AUTO_SUGGESTION_SOURCE = 'auto_suggestion'.freeze
  START_KEY = Psr::TravelDates::DateNormalizer::START_KEY
  END_KEY = Psr::TravelDates::DateNormalizer::END_KEY

  def self.fetch(conversation)
    raw = conversation&.additional_attributes&.dig(ATTR_KEY)
    raw.is_a?(Hash) ? raw : nil
  end

  def self.save!(conversation, extraction:, update_result: {}, **options)
    payload = build_payload(conversation, extraction: extraction, update_result: update_result, **options)
    with_locked_conversation(conversation) do |locked|
      attrs = (locked.additional_attributes || {}).deep_dup
      attrs[ATTR_KEY] = payload
      locked.update!(additional_attributes: attrs)
    end
    payload
  end

  def self.clear!(conversation)
    return false unless conversation

    cleared = false
    with_locked_conversation(conversation) do |locked|
      attrs = locked.additional_attributes
      next unless attrs.is_a?(Hash) && attrs.key?(ATTR_KEY)

      updated = attrs.deep_dup
      updated.delete(ATTR_KEY)
      locked.update!(additional_attributes: updated)
      cleared = true
    end
    cleared
  end

  def self.with_locked_conversation(conversation)
    locked = Conversation.find(conversation.id)
    locked.with_lock { yield locked }
  end

  def self.build_payload(conversation, extraction:, update_result:, **options)
    result = update_result.is_a?(Hash) ? update_result : {}
    {
      'status' => 'suggestion',
      'source' => options.fetch(:source, SOURCE).to_s,
      'conflict' => options.fetch(:conflict, true) == true,
      'incoherent_with_existing' => incoherent_update?(result),
      'conflicts' => serialize_conflicts(result[:conflicts]),
      'extracted' => { START_KEY => extraction[:data_de_chegada], END_KEY => extraction[:fim_da_viagem] },
      'existing' => serialize_existing(result[:existing], conversation.contact),
      'confidence' => extraction[:confidence].to_s,
      'evidence' => extraction[:evidence],
      'interests' => Array(extraction[:interests]),
      'created_at' => Time.current.utc.iso8601
    }
  end

  def self.incoherent_update?(update_result)
    update_result[:status] == :invalid && update_result[:reason] == :incoherent_dates
  end

  def self.serialize_conflicts(conflicts)
    return {} unless conflicts.is_a?(Hash)

    conflicts.each_with_object({}) do |(key, entry), acc|
      next unless entry.is_a?(Hash)

      acc[key.to_s] = {
        'existing' => entry[:existing] || entry['existing'],
        'incoming' => entry[:incoming] || entry['incoming']
      }
    end
  end

  def self.serialize_existing(existing, contact)
    source = existing.is_a?(Hash) ? existing.stringify_keys : Psr::TravelDates::DateNormalizer.contact_dates(contact)
    {
      START_KEY => source[START_KEY],
      END_KEY => source[END_KEY]
    }
  end

  private_class_method :with_locked_conversation, :build_payload, :incoherent_update?, :serialize_conflicts, :serialize_existing
end
