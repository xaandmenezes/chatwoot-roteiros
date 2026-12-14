class Psr::Ai::TranscriptWindow
  DEFAULT_HEAD_LIMIT = 20
  DEFAULT_HEAD_MAX_CHARS = 6_000
  GAP_MARKER_CONTENT = '[... mensagens intermediárias omitidas ...]'.freeze
  GAP_MARKER_TIMESTAMP = 'histórico'.freeze
  GAP_MARKER_SENDER = 'Sistema'.freeze

  def initialize(conversation, **options)
    @conversation = conversation
    @limit = options.fetch(:limit, Psr::Ai::MessageContent::DEFAULT_MESSAGE_LIMIT)
    @max_chars = options.fetch(:max_chars, Psr::Ai::MessageContent::DEFAULT_MAX_CHARS)
    @head_limit = options.fetch(:head_limit, DEFAULT_HEAD_LIMIT)
    @head_max_chars = [options.fetch(:head_max_chars, DEFAULT_HEAD_MAX_CHARS), @max_chars].min
    @include_private = options.fetch(:include_private, false)
    @time_zone = options.fetch(:time_zone, Psr::Ai::MessageContent::DEFAULT_TIME_ZONE)
  end

  def entries
    fetched = fetch_ordered(:desc, @limit + 1)
    overflow_message = fetched.size > @limit ? fetched.last : nil
    tail_messages = overflow_message ? fetched.first(@limit) : fetched
    tail_result = collect_entries(tail_messages, @max_chars, prepend: true)

    return tail_result[:entries] unless needs_head_and_tail?(overflow_message, tail_result)

    build_head_and_tail(tail_messages, overflow_message: overflow_message)
  end

  private

  def needs_head_and_tail?(overflow_message, tail_result)
    return true if overflow_message || tail_result[:dropped]

    tail_result[:truncated] && tail_result[:entries].size > 1
  end

  def build_head_and_tail(tail_messages, overflow_message:)
    head_result = collect_entries(fetch_ordered(:asc, @head_limit), @head_max_chars, prepend: false)
    head_entries = head_result[:entries]
    last_head_key = order_key(head_result[:last_message]) if head_result[:last_message]
    remaining_budget = [@max_chars - head_result[:chars], 0].max
    tail_result = collect_tail_after_head(tail_messages, last_head_key, remaining_budget)

    combine_segments(head_entries, tail_result[:entries], gap: gap_between?(overflow_message, last_head_key, tail_result))
  end

  def collect_tail_after_head(tail_messages, last_head_key, remaining_budget)
    filtered = last_head_key ? tail_messages.select { |message| after_key?(message, last_head_key) } : tail_messages
    collect_entries(filtered, remaining_budget, prepend: true)
  end

  def combine_segments(head_entries, tail_entries, gap:)
    return head_entries + [gap_marker_entry] + tail_entries if gap && head_entries.any? && tail_entries.any?

    head_entries + tail_entries
  end

  def gap_between?(overflow_message, last_head_key, tail_result)
    return true if tail_result[:dropped]
    return false unless overflow_message

    last_head_key.nil? || after_key?(overflow_message, last_head_key)
  end

  def fetch_ordered(direction, count)
    scope = Psr::Ai::MessageContent.eligible_messages_scope(@conversation, include_private: @include_private)
    Psr::Ai::MessageContent.preload_for(scope).reorder(created_at: direction, id: direction).limit(count).to_a
  end

  def order_key(message)
    [message.created_at, message.id]
  end

  def after_key?(message, boundary_key)
    (order_key(message) <=> boundary_key).positive?
  end

  def collect_entries(messages, max_chars, prepend:)
    state = { entries: [], chars: 0, dropped: false, truncated: false, last_message: nil }
    remaining = max_chars

    messages.each do |message|
      entry, was_truncated = build_bounded_entry(message, remaining)
      next if entry == :skip

      if entry == :budget_exhausted
        state[:dropped] = true
        break
      end

      remaining -= entry[:content].length
      record_entry(state, entry, message: message, was_truncated: was_truncated, prepend: prepend)
    end

    state
  end

  def record_entry(state, entry, message:, was_truncated:, prepend:)
    state[:chars] += entry[:content].length
    state[:truncated] ||= was_truncated
    state[:last_message] = message unless prepend
    prepend ? state[:entries].prepend(entry) : state[:entries].push(entry)
  end

  def build_bounded_entry(message, remaining)
    return [:skip, false] if message.deleted

    text = Psr::Ai::MessageContent.text_for(message)
    return [:skip, false] if text.blank?
    return [:budget_exhausted, false] if remaining <= 0

    entry = Psr::Ai::MessageContent.build_entry_from_text(message, text[0, remaining], @time_zone)
    [entry, text.length > remaining]
  end

  def gap_marker_entry
    {
      id: nil,
      sender: GAP_MARKER_SENDER,
      role: 'system',
      private: false,
      content: GAP_MARKER_CONTENT,
      created_at: GAP_MARKER_TIMESTAMP
    }
  end
end
