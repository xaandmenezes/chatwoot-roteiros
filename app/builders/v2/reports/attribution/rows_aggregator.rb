require 'csv-safe'

class V2::Reports::Attribution::RowsAggregator
  ATTRIBUTED_CHANNELS = %w[meta_ads tracked_link].freeze
  STRING_SORT_COLUMNS = %w[channel campaign].freeze
  MAX_EXPORT_ROWS = 5000
  MAX_DETAILS = 5
  CSV_HEADERS = [
    'Channel', 'Source', 'Medium', 'Campaign', 'Content',
    'Ref Codes (top 5)', 'Ad IDs (top 5)', 'Conversations', 'Open', 'Resolved', 'Pending'
  ].freeze
  STATUS_MAP = {
    'open' => :open,
    0 => :open,
    'resolved' => :resolved,
    1 => :resolved,
    'pending' => :pending,
    2 => :pending,
    'snoozed' => :snoozed,
    3 => :snoozed
  }.freeze

  def initialize(counts:, sort_by:, sort_order:, page:, per_page:)
    @grouped_counts = counts.fetch(:rows)
    @detail_counts = counts.fetch(:details)
    @sort_by = sort_by.to_sym
    @sort_order = sort_order
    @page = page
    @per_page = per_page
  end

  def paginated_rows
    offset = (@page - 1) * @per_page
    sorted_rows.slice(offset, @per_page) || []
  end

  def meta
    {
      total_rows: sorted_rows.size,
      page: @page,
      per_page: @per_page
    }
  end

  def to_csv
    CSVSafe.generate(headers: true) do |csv|
      csv << CSV_HEADERS
      sorted_rows.first(MAX_EXPORT_ROWS).each do |row|
        csv << csv_row_values(row)
      end
    end
  end

  def sorted_rows
    @sorted_rows ||= aggregated_rows.sort { |left, right| compare_rows(left, right) }
  end

  def summary
    by_channel = { meta_ads: 0, tracked_link: 0, untracked: 0 }
    status_totals = { open: 0, resolved: 0 }

    sorted_rows.each do |row|
      by_channel[row[:channel].to_sym] += row[:conversations_count]
      status_totals[:open] += row[:open_count]
      status_totals[:resolved] += row[:resolved_count]
    end

    { by_channel: by_channel, status_totals: status_totals }
  end

  private

  def aggregated_rows
    rows_by_key = {}

    @grouped_counts.each do |group_key, count|
      *dimensions, raw_status = group_key
      key = normalized_dimension_key(dimensions)
      row = (rows_by_key[key] ||= build_empty_row(key))
      accumulate_status_counts(row, raw_status, count)
    end

    add_details(rows_by_key)
    rows_by_key.values
  end

  def add_details(rows_by_key)
    @detail_counts.each do |field, counts|
      apply_detail_counts(rows_by_key, field, counts)
    end
  end

  def apply_detail_counts(rows_by_key, field, counts)
    frequencies = Hash.new { |hash, key| hash[key] = Hash.new(0) }
    counts.each do |group_key, count|
      *dimensions, value = group_key
      frequencies[normalized_dimension_key(dimensions)][value] += count if value.present?
    end
    frequencies.each do |key, values|
      row = rows_by_key[key]
      next unless row

      row[:"#{field}s"] = top_values(values)
      row[:"#{field}s_count"] = values.size
    end
  end

  def top_values(values)
    values.sort_by { |value, count| [-count, value] }.first(MAX_DETAILS).map(&:first)
  end

  def normalized_dimension_key(dimensions)
    channel, source, medium, campaign, content = dimensions
    [
      ATTRIBUTED_CHANNELS.include?(channel) ? channel : 'untracked',
      source.presence,
      medium.presence,
      campaign.presence,
      content.presence
    ]
  end

  def build_empty_row(key)
    {
      channel: key[0],
      source: key[1],
      medium: key[2],
      campaign: key[3],
      content: key[4],
      ref_codes: [],
      ref_codes_count: 0,
      ad_ids: [],
      ad_ids_count: 0,
      conversations_count: 0,
      open_count: 0,
      resolved_count: 0,
      pending_count: 0
    }
  end

  def accumulate_status_counts(row, raw_status, count)
    row[:conversations_count] += count
    case STATUS_MAP[raw_status]
    when :open then row[:open_count] += count
    when :resolved then row[:resolved_count] += count
    when :pending then row[:pending_count] += count
    end
  end

  def compare_rows(left, right)
    primary = compare_primary(left[@sort_by], right[@sort_by])
    return primary unless primary.zero?

    tie_breaker = right[:conversations_count] <=> left[:conversations_count]
    return tie_breaker unless tie_breaker.zero?

    %i[channel campaign source medium content].map { |field| left[field].to_s } <=>
      %i[channel campaign source medium content].map { |field| right[field].to_s }
  end

  def compare_primary(left_val, right_val)
    if STRING_SORT_COLUMNS.include?(@sort_by.to_s)
      compare_strings(left_val, right_val)
    else
      cmp = left_val <=> right_val
      @sort_order == 'desc' ? -cmp : cmp
    end
  end

  def compare_strings(left_val, right_val)
    return 0 if left_val.nil? && right_val.nil?
    return 1 if left_val.nil?
    return -1 if right_val.nil?

    cmp = left_val.downcase <=> right_val.downcase
    @sort_order == 'desc' ? -cmp : cmp
  end

  def csv_row_values(row)
    [
      row[:channel],
      row[:source],
      row[:medium],
      row[:campaign],
      row[:content],
      csv_details(row[:ref_codes], row[:ref_codes_count]),
      csv_details(row[:ad_ids], row[:ad_ids_count]),
      row[:conversations_count],
      row[:open_count],
      row[:resolved_count],
      row[:pending_count]
    ]
  end

  def csv_details(values, count)
    result = values.join(', ')
    count > MAX_DETAILS ? "#{result} +#{count - MAX_DETAILS}" : result
  end
end
