require 'csv-safe'

class V2::Reports::Attribution::RowsAggregator
  ATTRIBUTED_CHANNELS = %w[meta_ads tracked_link].freeze
  STRING_SORT_COLUMNS = %w[channel campaign].freeze
  MAX_EXPORT_ROWS = 5000
  CSV_HEADERS = [
    'Channel', 'Source', 'Medium', 'Campaign', 'Content',
    'Ad ID', 'Ref Code', 'Conversations', 'Open', 'Resolved', 'Pending'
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

  def initialize(grouped_counts:, sort_by:, sort_order:, page:, per_page:)
    @grouped_counts = grouped_counts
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

  private

  def aggregated_rows
    rows_by_key = {}

    @grouped_counts.each do |group_key, count|
      *dimensions, raw_status = group_key
      key = normalized_dimension_key(dimensions)
      row = (rows_by_key[key] ||= build_empty_row(key))
      accumulate_status_counts(row, raw_status, count)
    end

    rows_by_key.values
  end

  def normalized_dimension_key(dimensions)
    channel, source, medium, campaign, content, ad_id, ref_code = dimensions
    [
      ATTRIBUTED_CHANNELS.include?(channel) ? channel : 'untracked',
      source.presence,
      medium.presence,
      campaign.presence,
      content.presence,
      ad_id.presence,
      ref_code.presence
    ]
  end

  def build_empty_row(key)
    {
      channel: key[0],
      source: key[1],
      medium: key[2],
      campaign: key[3],
      content: key[4],
      ad_id: key[5],
      ref_code: key[6],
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

    [left[:channel].to_s, left[:campaign].to_s, left[:ad_id].to_s, left[:ref_code].to_s] <=>
      [right[:channel].to_s, right[:campaign].to_s, right[:ad_id].to_s, right[:ref_code].to_s]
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
      row[:ad_id],
      row[:ref_code],
      row[:conversations_count],
      row[:open_count],
      row[:resolved_count],
      row[:pending_count]
    ]
  end
end
