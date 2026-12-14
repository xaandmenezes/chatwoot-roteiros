require 'time'

class UmblerImport::MessagePaginator
  MICROSECOND = Rational(1, 1_000_000)
  DEFAULT_TAKE = 250
  DEFAULT_MAX_PAGES = 200

  def initialize(client:, take: DEFAULT_TAKE, max_pages: DEFAULT_MAX_PAGES)
    @client = client
    @take = take
    @max_pages = max_pages
  end

  def fetch_all(chat_id:, initial_from_utc: nil)
    cursor_time = parse_cursor_time(initial_from_utc)
    seen_ids = Set.new
    collected = []

    paginate(chat_id, cursor_time, seen_ids, collected)
    sort_chronologically(collected)
  end

  private

  def paginate(chat_id, cursor_time, seen_ids, collected)
    state = { cursor: cursor_time, previous_oldest: nil, retried_step: false, completed: false }

    @max_pages.times do
      break unless step_page(chat_id, seen_ids, collected, state)
    end

    return if state[:completed]

    raise UmblerImport::Client::Error, "Umbler message pagination exceeded max_pages (#{@max_pages}); chat history would be truncated"
  end

  def step_page(chat_id, seen_ids, collected, state)
    formatted_cursor = format_cursor(state[:cursor])
    items = @client.fetch_relative_messages(chat_id: chat_id, from_event_utc: formatted_cursor, take: @take)
    return mark_completed(state) if items.empty?

    new_count = append_unseen(items, seen_ids, collected)
    oldest_time = oldest_message_time(items)
    return mark_completed(state) if items.size < @take
    raise UmblerImport::Client::Error, 'Umbler returned a full message page without valid timestamps' if oldest_time.nil?

    advance_state(state, oldest_time, new_count, formatted_cursor)
  end

  def mark_completed(state)
    state[:completed] = true
    false
  end

  def append_unseen(items, seen_ids, collected)
    new_count = 0
    items.each do |item|
      id = item['id'].to_s.strip
      next if id.blank? || !seen_ids.add?(id)

      collected << [item, collected.size]
      new_count += 1
    end
    new_count
  end

  def advance_state(state, oldest_time, new_count, current_formatted)
    next_cursor, retried_step = compute_next_cursor(state, oldest_time, new_count, current_formatted)
    return mark_completed(state) unless next_cursor

    state[:cursor] = next_cursor
    state[:previous_oldest] = oldest_time
    state[:retried_step] = retried_step
    true
  end

  def compute_next_cursor(state, oldest_time, new_count, current_formatted)
    return retry_step_cursor(state, oldest_time) if new_count.zero?

    overlap = overlap_cursor_for(state, oldest_time, current_formatted)
    return [overlap, false] if overlap

    [floor_microsecond(oldest_time) - MICROSECOND, false]
  end

  def retry_step_cursor(state, oldest_time)
    return [nil, false] if state[:retried_step]

    [floor_microsecond([state[:cursor], oldest_time].min) - MICROSECOND, true]
  end

  def overlap_cursor_for(state, oldest_time, current_formatted)
    return unless oldest_time < state[:cursor]
    return if state[:previous_oldest] && oldest_time >= state[:previous_oldest]

    overlap = ceil_microsecond(oldest_time) + MICROSECOND
    candidate = overlap < state[:cursor] && format_cursor(overlap) != current_formatted ? overlap : floor_microsecond(oldest_time)
    candidate if format_cursor(candidate) != current_formatted
  end

  def ceil_microsecond(time)
    Time.at((time.to_r * 1_000_000).ceil * MICROSECOND).utc
  end

  def floor_microsecond(time)
    Time.at((time.to_r * 1_000_000).floor * MICROSECOND).utc
  end

  def format_cursor(time)
    time.utc.iso8601(6)
  end

  def oldest_message_time(items)
    items.filter_map { |item| parse_time(item['eventAtUTC']) || parse_time(item['createdAtUTC']) }.min
  end

  def sort_chronologically(collected)
    collected.sort_by do |item, seen_index|
      event_time = parse_time(item['eventAtUTC'])
      created_time = parse_time(item['createdAtUTC'])
      primary = event_time || created_time || Time.at(0).utc
      secondary = created_time || primary
      [primary, secondary, -seen_index, item['id'].to_s]
    end.map(&:first)
  end

  def parse_cursor_time(initial_from_utc)
    return 1.day.from_now.utc if initial_from_utc.blank?

    parsed = parse_time(initial_from_utc)
    raise ArgumentError, 'Invalid initial_from_utc timestamp' unless parsed

    parsed
  end

  def parse_time(value)
    return value.utc if value.is_a?(Time)
    return if value.blank?

    Time.iso8601(value.to_s).utc
  rescue ArgumentError
    nil
  end
end
