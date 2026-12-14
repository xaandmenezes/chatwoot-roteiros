require 'time'

class UmblerImport::RyzeOverlapGuard
  DEFAULT_WEBHOOK_SKEW_BUFFER = 5.seconds

  def self.non_umbler_condition
    Arel::Nodes::InfixOperation.new(
      '->>',
      Message.arel_table[:additional_attributes],
      Arel::Nodes.build_quoted('umbler_historical_import')
    ).is_distinct_from('true')
  end

  def self.earliest_non_umbler_message_at(conversation: nil, contact: nil, inbox: nil)
    conversation_ids = candidate_conversation_ids(conversation: conversation, contact: contact, inbox: inbox)
    return if conversation_ids.empty?

    earliest_messages = Message.reorder(nil)
                               .where(conversation_id: conversation_ids, message_type: %i[incoming outgoing], private: false)
                               .where(non_umbler_condition)
                               .order(created_at: :asc, id: :asc)
                               .limit(5)
                               .pluck(:created_at, :content_attributes)
    earliest_messages.filter_map { |created_at, content_attrs| effective_live_timestamp(created_at, content_attrs) }.min
  end

  def self.live_conversation?(conversation)
    return false unless conversation
    return true unless conversation.additional_attributes&.fetch('umbler_historical_import', nil) == true

    conversation.messages.reorder(nil).where(non_umbler_condition).exists?
  end

  def self.cutoff_for(overlap_channel:, conversation: nil, contact: nil, inbox: nil, options: {})
    return unless overlap_channel

    explicit_cutoff = options[:explicit_cutoff_at]&.utc
    skew_buffer = options.fetch(:skew_buffer, DEFAULT_WEBHOOK_SKEW_BUFFER)
    earliest = earliest_non_umbler_message_at(conversation: conversation, contact: contact, inbox: inbox)
    live_cutoff = earliest ? earliest - skew_buffer : nil

    [live_cutoff, explicit_cutoff].compact.min
  end

  def self.filter_raw_messages(raw_messages, cutoff:, until_at: nil, fallback_time: nil)
    result = { kept: [], skipped_overlap: 0, skipped_until: 0 }
    raw_messages.each do |msg|
      case classify_raw_message(msg, cutoff: cutoff, until_at: until_at, fallback_time: fallback_time)
      when :overlap then result[:skipped_overlap] += 1
      when :until then result[:skipped_until] += 1
      else result[:kept] << msg
      end
    end
    result
  end

  def self.classify_raw_message(raw_message, cutoff:, until_at:, fallback_time:)
    timestamp = message_timestamp(raw_message, fallback_time: fallback_time)
    return :overlap if cutoff && (timestamp.nil? || timestamp >= cutoff)
    return :until if until_at && timestamp && timestamp > until_at

    :keep
  end

  def self.filter_mapped_messages(mapped_messages, cutoff:)
    return [mapped_messages, 0] unless cutoff

    kept, dropped = mapped_messages.partition do |entry|
      created_at = entry.attributes[:created_at]
      created_at.present? && created_at < cutoff
    end
    [kept, dropped.size]
  end

  def self.adjust_timestamps_for_filtered(timestamps, filtered_messages, overlap_skipped)
    return timestamps unless overlap_skipped.positive? && filtered_messages.any?

    times = filtered_messages.filter_map { |entry| entry.attributes[:created_at] }
    times.any? ? timestamps.merge(first_message_at: times.min, last_activity_at: times.max) : timestamps
  end

  def self.message_timestamp(raw_message, fallback_time: nil)
    parse_time(raw_message['eventAtUTC']) || parse_time(raw_message['createdAtUTC']) || fallback_time
  end

  def self.parse_time(value)
    return value.utc if value.is_a?(Time)
    return if value.blank?

    Time.iso8601(value.to_s).utc
  rescue ArgumentError
    nil
  end

  class << self
    private

    def candidate_conversation_ids(conversation:, contact:, inbox:)
      ids = []
      ids << conversation.id if conversation
      if contact && inbox
        inbox_convs = Conversation.where(account_id: contact.account_id, inbox_id: inbox.id, contact_id: contact.id)
                                  .includes(:contact_inbox)
                                  .to_a
        ids.concat(inbox_convs.reject { |conv| group_conversation?(conv) }.map(&:id))
      end
      ids.uniq
    end

    def group_conversation?(conversation)
      jid = conversation.additional_attributes&.fetch('whatsapp_jid', nil)
      source_id = conversation.contact_inbox&.source_id
      [jid, source_id].any? { |value| value.is_a?(String) && value.end_with?('@g.us') }
    end

    def effective_live_timestamp(created_at, content_attrs)
      times = []
      times << created_at.utc if created_at.present?
      external = extract_external_created_at(content_attrs)
      times << external if external
      times.min
    end

    def extract_external_created_at(content_attrs)
      raw = content_attrs.is_a?(Hash) ? content_attrs['external_created_at'] : nil
      return if raw.blank?

      epoch = Integer(raw.to_s, 10, exception: false)
      Time.at(epoch).utc if epoch&.positive?
    end
  end
end
