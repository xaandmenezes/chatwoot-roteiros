require 'digest'
require 'json'

class Ryze::PayloadSchemaLogger
  MAX_DEPTH = 10
  MAX_PATHS = 120
  MAX_KEY_LENGTH = 48
  REDACTED_KEY = '<redacted_key>'.freeze
  ALLOWED_CHAT_TYPES = %w[private group].freeze
  ALLOWED_MESSAGE_TYPES = %w[
    text image audio video document sticker reaction
    message_edit message_revoke protocol_message interactive button
  ].freeze

  def self.log_if_enabled(params)
    return unless ENV['RYZE_LOG_PAYLOAD_SCHEMA'] == 'true'

    new(params).log
  rescue StandardError => e
    Rails.logger.warn("Ryze payload schema log failed (#{e.class})")
  end

  def initialize(params)
    @params = params
    @paths = {}
  end

  def log
    data = @params.respond_to?(:[]) ? @params[:data] : nil
    return unless data.is_a?(ActionController::Parameters) && data[:direction] == 'incoming'

    walk_hash(data.to_unsafe_h, nil, 0)
    Rails.logger.info(format_log_line(data))
  end

  private

  def format_log_line(data)
    format(
      'Ryze payload schema direction=incoming chat_type=%<chat_type>s message_type=%<message_type>s id_hash=%<id_hash>s keys=%<keys>s',
      chat_type: allowlisted_chat_type(data),
      message_type: allowlisted_message_type(data),
      id_hash: hashed_source_id(data),
      keys: JSON.generate(@paths)
    )
  end

  def allowlisted_chat_type(data)
    chat = data[:chat]
    raw_type = chat.is_a?(ActionController::Parameters) ? chat[:type] : nil
    ALLOWED_CHAT_TYPES.include?(raw_type) ? raw_type : 'other'
  end

  def allowlisted_message_type(data)
    message = data[:message]
    raw_type = message.is_a?(ActionController::Parameters) ? message[:type] : nil
    ALLOWED_MESSAGE_TYPES.include?(raw_type) ? raw_type : 'other'
  end

  def hashed_source_id(data)
    source_id = data[:id]
    return 'missing' unless source_id.is_a?(String) && source_id.present?

    Digest::SHA256.hexdigest(source_id).first(16)
  end

  def walk_hash(hash, prefix, depth)
    return if depth >= MAX_DEPTH

    hash.each do |key, value|
      break if @paths.size >= MAX_PATHS

      path = build_path(prefix, key)
      walk_value(value, path, depth)
    end
  end

  def walk_value(value, path, depth)
    if value.is_a?(Hash)
      return record_type(path, 'Hash') if value.empty? || depth + 1 >= MAX_DEPTH

      walk_hash(value, path, depth + 1)
    elsif value.is_a?(Array)
      walk_array(value, path, depth)
    else
      record_type(path, value.class.name)
    end
  end

  def walk_array(array, path, depth)
    return record_type(path, 'EmptyArray') if array.empty?
    return record_type(path, 'Array') if depth + 1 >= MAX_DEPTH

    walk_value(array[0], "#{path}[]", depth + 1)
  end

  def build_path(prefix, key)
    safe_key = sanitize_key(key)
    prefix ? "#{prefix}.#{safe_key}" : safe_key
  end

  def sanitize_key(key)
    raw = key.to_s
    return REDACTED_KEY if raw.include?('@') || raw.match?(/\d{6,}/) || raw.length > MAX_KEY_LENGTH

    raw
  end

  def record_type(path, type_name)
    return if @paths.size >= MAX_PATHS && !@paths.key?(path)

    types = (@paths[path] ||= [])
    types << type_name unless types.include?(type_name)
  end
end
