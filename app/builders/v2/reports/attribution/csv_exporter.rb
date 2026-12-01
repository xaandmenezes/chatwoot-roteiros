require 'csv-safe'

class V2::Reports::Attribution::CsvExporter
  MAX_EXPORT_ROWS = 5000
  MAX_DETAILS = 5
  CSV_HEADERS = [
    'Channel', 'Source', 'Medium', 'Campaign', 'Content',
    'Ref Codes (top 5)', 'Ad IDs (top 5)', 'Conversations', 'Open', 'Resolved', 'Pending',
    'Open Quote', 'Converted', 'Conversion Rate (%)'
  ].freeze

  def self.generate(rows)
    new(rows).generate
  end

  def initialize(rows)
    @rows = rows
  end

  def generate
    CSVSafe.generate(headers: true) do |csv|
      csv << CSV_HEADERS
      @rows.first(MAX_EXPORT_ROWS).each do |row|
        csv << row_values(row)
      end
    end
  end

  private

  def row_values(row)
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
