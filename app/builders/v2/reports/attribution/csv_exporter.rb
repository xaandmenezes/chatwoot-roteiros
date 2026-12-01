require 'csv-safe'

class V2::Reports::Attribution::CsvExporter
  MAX_EXPORT_ROWS = 5000
  MAX_DETAILS = 5
  CSV_HEADERS = [
    'Channel', 'Source', 'Medium', 'Campaign', 'Content',
    'Ref Codes (top 5)', 'Ad IDs (top 5)', 'Conversations', 'Open', 'Resolved', 'Pending',
    'Open Quote', 'Converted', 'Conversion Rate (%)'
  ].freeze

  VIEW_HEADERS = {
    'origin' => [
      'Origin', 'Origin Type', 'Leads', 'Share (%)', 'In Quote', 'In Quote (%)',
      'Paid', 'CVR (%)', 'Open', 'Resolved', 'Pending'
    ].freeze,
    'campaigns' => [
      'Campaign', 'Creative / Content', 'Origin', 'Origin Type', 'Leads', 'Share (%)',
      'In Quote', 'In Quote (%)', 'Paid', 'CVR (%)'
    ].freeze,
    'first_touch_bridge' => [
      'First Touch', 'Entry Bridge', 'Leads', 'Share (%)', 'In Quote', 'In Quote (%)',
      'Paid', 'CVR (%)'
    ].freeze,
    'passeio' => [
      'Tour', 'Leads', 'Share (%)', 'In Quote', 'In Quote (%)', 'Paid', 'CVR (%)'
    ].freeze,
    'travel_month' => [
      'Travel Month', 'Leads', 'Share (%)', 'In Quote', 'In Quote (%)', 'Paid', 'CVR (%)'
    ].freeze
  }.freeze

  ORIGIN_TYPE_LABELS = {
    'tracked_link' => 'Tracked Link',
    'ad' => 'Ad',
    'text_rule' => 'Text Rule',
    'tag' => 'Tag',
    'unknown' => 'No Origin'
  }.freeze

  def self.generate(rows, view: nil)
    new(rows, view: view).generate
  end

  def initialize(rows, view: nil)
    @rows = rows
    @view = view&.to_s.presence
  end

  def generate
    CSVSafe.generate(headers: true) do |csv|
      csv << headers
      @rows.first(MAX_EXPORT_ROWS).each do |row|
        csv << row_values(row)
      end
    end
  end

  private

  def headers
    @view ? VIEW_HEADERS.fetch(@view) : CSV_HEADERS
  end

  ROW_BUILDERS = {
    'origin' => :origin_row_values,
    'campaigns' => :campaigns_row_values,
    'first_touch_bridge' => :first_touch_bridge_row_values,
    'passeio' => :passeio_row_values,
    'travel_month' => :travel_month_row_values
  }.freeze

  def row_values(row)
    builder_method = ROW_BUILDERS[@view]
    builder_method ? send(builder_method, row) : legacy_row_values(row)
  end

  def passeio_row_values(row)
    single_dimension_row_values(row[:passeio] || 'Unidentified Tour', row)
  end

  def travel_month_row_values(row)
    single_dimension_row_values(row[:travel_month] || 'No Travel Month', row)
  end

  def origin_row_values(row)
    [
      row[:origin_label] || 'No Origin',
      ORIGIN_TYPE_LABELS.fetch(row[:origin_type].to_s, 'No Origin'),
      *funnel_row_values(row),
      row[:open_count],
      row[:resolved_count],
      row[:pending_count]
    ]
  end

  def campaigns_row_values(row)
    [
      row[:campaign_label] || 'No Campaign',
      row[:content_label] || '-',
      row[:origin_label] || 'No Origin',
      ORIGIN_TYPE_LABELS.fetch(row[:origin_type].to_s, 'No Origin'),
      *funnel_row_values(row)
    ]
  end

  def first_touch_bridge_row_values(row)
    [
      row[:first_touch_label] || 'No First Touch',
      row[:bridge_label] || 'Direct / No Bridge',
      *funnel_row_values(row)
    ]
  end

  def single_dimension_row_values(label, row)
    [label, *funnel_row_values(row)]
  end

  def funnel_row_values(row)
    [
      row[:conversations_count],
      row[:share_of_total],
      row[:open_quote_count],
      row[:open_quote_rate],
      row[:converted_count],
      row[:conversion_rate]
    ]
  end

  def legacy_row_values(row)
    [
      row[:channel],
      row[:source],
      row[:medium],
      row[:campaign],
      row[:content],
      format_details(row[:ref_codes], row[:ref_codes_count]),
      format_details(row[:ad_ids], row[:ad_ids_count]),
      row[:conversations_count],
      row[:open_count],
      row[:resolved_count],
      row[:pending_count],
      row[:open_quote_count],
      row[:converted_count],
      row[:conversion_rate]
    ]
  end

  def format_details(values, count)
    result = values.join(', ')
    count > MAX_DETAILS ? "#{result} +#{count - MAX_DETAILS}" : result
  end
end
