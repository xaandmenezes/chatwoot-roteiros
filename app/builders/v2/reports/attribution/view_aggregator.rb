class V2::Reports::Attribution::ViewAggregator
  STRING_SORT_COLUMNS = %w[label campaign channel].freeze
  STATUS_MAP = V2::Reports::Attribution::RowsAggregator::STATUS_MAP

  def initialize(view_definition:, counts:, query:)
    @view_definition = view_definition
    @grouped_counts = counts.fetch(:rows)
    @funnel_counts = counts[:funnel] || {}
    @sort_by = normalize_sort_by(query.sort_by)
    @sort_order = query.sort_order
    @page = query.page
    @per_page = query.per_page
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

  def to_csv(view:)
    V2::Reports::Attribution::CsvExporter.generate(sorted_rows, view: view)
  end

  def sorted_rows
    @sorted_rows ||= aggregated_rows.sort { |left, right| compare_rows(left, right) }
  end

  private

  def normalize_sort_by(raw)
    key = raw.to_sym
    return :label if %i[campaign channel].include?(key)

    key
  end

  def aggregated_rows
    rows_by_key = {}

    @grouped_counts.each do |group_key, count|
      *raw_dimensions, raw_status = group_key
      key = @view_definition.normalize_tuple(raw_dimensions)
      row = (rows_by_key[key] ||= build_empty_row(key))
      accumulate_status_counts(row, raw_status, count)
    end

    apply_funnel_counts(rows_by_key)
    apply_rates(rows_by_key)
    rows_by_key.values
  end

  def build_empty_row(key)
    @view_definition.row_descriptor(key).merge(
      conversations_count: 0,
      open_count: 0,
      resolved_count: 0,
      pending_count: 0,
      open_quote_count: 0,
      open_quote_rate: 0.0,
      converted_count: 0,
      conversion_rate: 0.0,
      share_of_total: 0.0
    )
  end

  def accumulate_status_counts(row, raw_status, count)
    row[:conversations_count] += count
    case STATUS_MAP[raw_status]
    when :open then row[:open_count] += count
    when :resolved then row[:resolved_count] += count
    when :pending then row[:pending_count] += count
    end
  end

  def apply_funnel_counts(rows_by_key)
    apply_role_counts(rows_by_key, :open_quote_count, @funnel_counts[:open_quote])
    apply_role_counts(rows_by_key, :converted_count, @funnel_counts[:converted])
  end

  def apply_role_counts(rows_by_key, field, counts)
    return if counts.blank?

    counts.each do |raw_dimensions, count|
      key = @view_definition.normalize_tuple(raw_dimensions)
      row = rows_by_key[key]
      row[field] += count if row
    end
  end

  def apply_rates(rows_by_key)
    grand_total = rows_by_key.values.sum { |row| row[:conversations_count] }

    rows_by_key.each_value do |row|
      total = row[:conversations_count]
      row[:open_quote_rate] = percentage(row[:open_quote_count], total)
      row[:conversion_rate] = percentage(row[:converted_count], total)
      row[:share_of_total] = percentage(total, grand_total)
    end
  end

  def percentage(numerator, denominator)
    return 0.0 unless denominator.positive?

    ((numerator.to_f / denominator) * 100).round(2)
  end

  def compare_rows(left, right)
    primary = compare_primary(left[@sort_by], right[@sort_by])
    return primary unless primary.zero?

    tie_breaker = right[:conversations_count] <=> left[:conversations_count]
    return tie_breaker unless tie_breaker.zero?

    left[:label].to_s.downcase <=> right[:label].to_s.downcase
  end

  def compare_primary(left_val, right_val)
    if STRING_SORT_COLUMNS.include?(@sort_by.to_s)
      compare_strings(left_val, right_val)
    else
      cmp = (left_val || 0) <=> (right_val || 0)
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
end
