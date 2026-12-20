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
  end

  def enabled?
    @enabled
  end

  def record_before_mutation(conversation:, existing:)
    return unless enabled?
    return if @recorded_conversations.include?(conversation.id)

    FileUtils.mkdir_p(File.dirname(@path))
    File.open(@path, 'a') { |file| file.puts(JSON.generate(build_entry(conversation, existing))) }
    @recorded_conversations.add(conversation.id)
    @recorded_count += 1
  end

  private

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
      value = record.public_send(col)
      value.respond_to?(:iso8601) ? value.utc.iso8601(6) : value
    end
  end
end
