require 'fileutils'
require 'json'

class Psr::AttributionBackfill::SnapshotStore
  SNAPSHOT_COLUMNS = %w[
    resolution_method confidence origin_channel origin_label route_name route_slug ref_code
    utm_source utm_medium utm_campaign campaign_label utm_content content_label
    passeio travel_month landing_path referrer ad_id ctwa_clid ad_url ad_title
    first_touch_source first_touch_medium first_touch_campaign first_touch_referrer
    first_touch_landing_path first_touch_at clicked_at message_at click_to_message_seconds
    sticky_hit evidence
  ].freeze

  attr_reader :path, :recorded_count

  def initialize(path:, enabled:)
    @path = path.to_s.strip.presence
    @enabled = enabled && @path.present?
    @recorded_count = 0
    @recorded_conversations = Set.new
    @verified_account_id = nil
  end

  def enabled?
    @enabled
  end

  def record_before_mutation(conversation:, existing:)
    return unless enabled?
    return if @recorded_conversations.include?(conversation.id)

    append_entry(conversation, existing)
    @recorded_conversations.add(conversation.id)
    @recorded_count += 1
  end

  private

  def append_entry(conversation, existing)
    FileUtils.mkdir_p(File.dirname(@path))
    File.open(@path, 'a+') do |file|
      file.flock(File::LOCK_EX)
      verify_file_account!(file, conversation.account_id)
      file.seek(0, IO::SEEK_END)
      file.puts(JSON.generate(build_entry(conversation, existing)))
      file.flush
    ensure
      file.flock(File::LOCK_UN)
    end
  end

  def verify_file_account!(file, expected_account_id)
    if @verified_account_id
      return if @verified_account_id == expected_account_id

      raise ArgumentError, "Snapshot file #{@path} belongs to account_id=#{@verified_account_id}, expected #{expected_account_id}"
    end

    file.rewind
    first_line = file.each_line.find { |line| line.strip.present? }
    verify_first_line_account!(first_line, expected_account_id) if first_line
    @verified_account_id = expected_account_id
  end

  def verify_first_line_account!(first_line, expected_account_id)
    entry = JSON.parse(first_line)
    file_account_id = entry.is_a?(Hash) ? entry['account_id'] : nil
    return if file_account_id == expected_account_id

    raise ArgumentError, "Snapshot file #{@path} belongs to account_id=#{file_account_id}, expected #{expected_account_id}"
  rescue JSON::ParserError => e
    raise ArgumentError, "Snapshot file #{@path} has invalid JSON on first line: #{e.message}"
  end

  def build_entry(conversation, existing)
    {
      'account_id' => conversation.account_id,
      'conversation_id' => conversation.id,
      'display_id' => conversation.display_id,
      'action' => existing.present? ? 'updated' : 'created',
      'snapshot' => existing.present? ? serialize_record(existing) : nil,
      'recorded_at' => Time.current.utc.iso8601
    }
  end

  def serialize_record(record)
    SNAPSHOT_COLUMNS.index_with do |col|
      value = record.is_a?(Hash) ? record[col] : record.public_send(col)
      value.respond_to?(:iso8601) ? value.utc.iso8601(6) : value
    end
  end
end
