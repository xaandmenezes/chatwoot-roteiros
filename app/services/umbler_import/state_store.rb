require 'fileutils'
require 'json'
require 'securerandom'

class UmblerImport::StateStore
  STATE_VERSION = 1
  MAX_RECORDED_FAILURES = 500
  SAFE_BATCH_ID_PATTERN = /\A[A-Za-z0-9._-]{1,128}\z/
  PHONE_REDACT_PATTERN = /\+?\d[\d\s\-().]{8,18}\d/

  DEFAULT_STATS = {
    'chats_seen' => 0, 'chats_processed' => 0, 'chats_created' => 0, 'chats_merged' => 0,
    'chats_skipped_group' => 0, 'chats_skipped_invalid_phone' => 0, 'chats_skipped_empty' => 0,
    'chats_skipped_out_of_window' => 0, 'chats_skipped_ryze_overlap' => 0,
    'chats_skipped_already_imported' => 0, 'chats_failed' => 0,
    'contacts_created' => 0, 'contacts_reused' => 0,
    'messages_total' => 0, 'messages_imported' => 0, 'messages_deduped' => 0,
    'messages_skipped_ryze_overlap' => 0,
    'media_total' => 0, 'media_downloaded' => 0, 'media_fallback' => 0, 'media_bytes' => 0
  }.freeze

  attr_reader :path

  def self.validate_batch_id!(batch_id)
    text = batch_id.to_s.strip
    valid = text.match?(SAFE_BATCH_ID_PATTERN) && text != '.' && text.exclude?('..')
    raise ArgumentError, "Invalid batch_id #{batch_id.inspect}" unless valid

    text
  end

  def self.default_path(batch_id)
    safe_id = validate_batch_id!(batch_id)
    Rails.root.join('storage', 'umbler_import_state', "#{safe_id}.json").to_s
  end

  def initialize(batch_id:, state_file: nil)
    @batch_id = self.class.validate_batch_id!(batch_id)
    @path = state_file.to_s.strip.presence || self.class.default_path(@batch_id)
  end

  def exists?
    File.exist?(@path)
  end

  def load_or_initialize(metadata:, channels:, explicit_checks: {})
    return load_existing!(metadata: metadata, channels: channels, explicit_checks: explicit_checks) if exists?

    build_initial_state(metadata: metadata, channels: channels)
  end

  def save!(state)
    state['updated_at'] = Time.current.utc.iso8601
    FileUtils.mkdir_p(File.dirname(@path))
    write_atomically!(JSON.pretty_generate(state))
    state
  end

  def record_failure(state, channel_id:, chat_id:, error:)
    failures = state['failures'] ||= []
    return if failures.size >= MAX_RECORDED_FAILURES

    failures << {
      'channel_id' => channel_id, 'umbler_chat_id' => chat_id,
      'error_class' => error.class.name, 'error_message' => sanitize_error_message(error.message),
      'at' => Time.current.utc.iso8601
    }
  end

  def apply_outcome!(state, outcome)
    stats = state['stats']
    stats['chats_processed'] += 1
    stats["chats_#{outcome.status}"] += 1 if stats.key?("chats_#{outcome.status}")
    stats[outcome.contact_created ? 'contacts_created' : 'contacts_reused'] += 1 if %i[created merged].include?(outcome.status)
    %w[messages_total messages_imported messages_deduped messages_skipped_ryze_overlap
       media_total media_downloaded media_fallback media_bytes].each do |key|
      stats[key] += outcome.public_send(key).to_i
    end
  end

  def advance_channel_cursor!(channel_state, next_skip, chat_id)
    channel_state['next_skip'] = next_skip
    channel_state['last_chat_id'] = chat_id
    channel_state['processed_in_channel'] += 1
  end

  private

  def load_existing!(metadata:, channels:, explicit_checks:)
    raw = JSON.parse(File.read(@path))
    raise ArgumentError, "Invalid state file format at #{@path}" unless raw.is_a?(Hash)

    validate_loaded_scope!(raw, metadata)
    validate_loaded_parameters!(raw, metadata, explicit_checks)
    raw['stats'] = DEFAULT_STATS.merge(raw['stats'].is_a?(Hash) ? raw['stats'] : {})
    raw['failures'] = Array(raw['failures'])
    raw['channels'] = merge_channel_entries(raw['channels'], channels)
    raw
  rescue JSON::ParserError => e
    raise ArgumentError, "Corrupted state file at #{@path}: #{e.message}"
  end

  def validate_loaded_scope!(raw, metadata)
    return if raw['account_id'] == metadata.fetch('account_id') && raw['inbox_id'] == metadata.fetch('inbox_id')

    raise ArgumentError,
          "State file #{@path} belongs to account=#{raw['account_id']} inbox=#{raw['inbox_id']}, " \
          "expected account=#{metadata['account_id']} inbox=#{metadata['inbox_id']}"
  end

  def validate_loaded_parameters!(raw, metadata, explicit_checks)
    check_param_match!(raw, 'batch_id', @batch_id) if explicit_checks[:batch_id]
    check_param_match!(raw, 'filter_mode', metadata['filter_mode']) if explicit_checks[:filter_mode]
    check_param_match!(raw, 'since', metadata['since']) if explicit_checks[:since]
    check_param_match!(raw, 'until', metadata['until']) if explicit_checks[:until]
  end

  def check_param_match!(raw, key, expected)
    return if raw[key].nil? || raw[key].to_s == expected.to_s

    raise ArgumentError, "State file #{@path} has #{key}=#{raw[key].inspect}, expected #{expected.inspect}"
  end

  def build_initial_state(metadata:, channels:)
    now = Time.current.utc.iso8601
    metadata.merge(
      'version' => STATE_VERSION, 'batch_id' => @batch_id, 'status' => 'in_progress',
      'started_at' => now, 'updated_at' => now, 'current_channel_id' => nil,
      'channels' => build_channel_entries(channels), 'stats' => DEFAULT_STATS.dup, 'failures' => []
    )
  end

  def merge_channel_entries(existing, channels)
    existing_map = existing.is_a?(Hash) ? existing : {}
    channels.each_with_object(existing_map.deep_dup) do |channel, acc|
      id = channel.fetch('id')
      acc[id] ||= default_channel_entry(channel)
      acc[id]['channel_name'] ||= channel['name']
    end
  end

  def build_channel_entries(channels)
    channels.each_with_object({}) { |channel, acc| acc[channel.fetch('id')] = default_channel_entry(channel) }
  end

  def default_channel_entry(channel)
    {
      'channel_id' => channel.fetch('id'), 'channel_name' => channel['name'], 'status' => 'pending',
      'next_skip' => 0, 'total_reported' => nil, 'last_chat_id' => nil, 'processed_in_channel' => 0
    }
  end

  def write_atomically!(payload)
    tmp_path = "#{@path}.tmp.#{Process.pid}.#{SecureRandom.hex(4)}"
    File.open(tmp_path, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
      file.write(payload)
      file.flush
      file.fsync
    end
    File.rename(tmp_path, @path)
  rescue StandardError
    FileUtils.rm_f(tmp_path) if tmp_path
    raise
  end

  def sanitize_error_message(message)
    message.to_s.gsub(PHONE_REDACT_PATTERN, '[REDACTED_PHONE]').gsub(/Bearer\s+\S+/i, 'Bearer [REDACTED]').truncate(240)
  end
end
