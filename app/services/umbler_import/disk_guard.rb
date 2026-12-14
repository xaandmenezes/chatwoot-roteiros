require 'open3'
require 'pathname'

class UmblerImport::DiskGuard
  class LowDiskSpaceError < StandardError
    attr_reader :free_gb, :min_free_gb

    def initialize(free_gb:, min_free_gb:, path:)
      @free_gb = free_gb
      @min_free_gb = min_free_gb
      super("Low disk space on #{path}: #{free_gb} GB free (minimum required: #{min_free_gb} GB)")
    end
  end

  DEFAULT_MIN_FREE_GB = 20.0
  DF_LINE_PATTERN = /\s+(\d+)\s+(\d+)\s+(\d+)\s+\d+%\s+/

  attr_reader :min_free_gb, :path

  def initialize(min_free_gb: DEFAULT_MIN_FREE_GB, path: nil, free_bytes_reader: nil)
    @min_free_gb = normalize_min_free_gb!(min_free_gb)
    @path = path.to_s.strip.presence || default_storage_path
    @free_bytes_reader = free_bytes_reader
  end

  def free_bytes
    return @free_bytes_reader.call(@path) if @free_bytes_reader

    read_df_available_bytes(resolve_existing_path(@path))
  end

  def free_gb
    bytes = free_bytes
    return unless bytes

    (bytes.to_f / 1.gigabyte).round(2)
  end

  def check!
    current_gb = free_gb
    return current_gb if @min_free_gb.zero?
    raise LowDiskSpaceError.new(free_gb: 0.0, min_free_gb: @min_free_gb, path: @path) if current_gb.nil?
    raise LowDiskSpaceError.new(free_gb: current_gb, min_free_gb: @min_free_gb, path: @path) if current_gb < @min_free_gb

    current_gb
  end

  private

  def normalize_min_free_gb!(value)
    return DEFAULT_MIN_FREE_GB if value.nil?

    parsed = parse_float!(value)
    raise ArgumentError, 'min_free_disk_gb must be non-negative' if parsed.negative? || !parsed.finite?

    parsed
  end

  def parse_float!(value)
    Float(value)
  rescue ArgumentError, TypeError
    raise ArgumentError, "Invalid min_free_disk_gb: #{value.inspect}"
  end

  def default_storage_path
    service = ActiveStorage::Blob.service
    return service.root.to_s if service.respond_to?(:root) && service.root.present?

    Rails.root.join('storage').to_s
  rescue StandardError
    Rails.root.join('storage').to_s
  end

  def resolve_existing_path(target)
    Pathname.new(target.to_s).expand_path.ascend do |candidate|
      return candidate.to_s if candidate.exist?
    end
    '/'
  end

  def read_df_available_bytes(target_path)
    output, status = Open3.capture2e('df', '-Pk', target_path)
    return unless status.success?

    data_line = output.lines.drop(1).find { |line| line.strip.present? }
    match = data_line&.match(DF_LINE_PATTERN)
    return unless match

    match[3].to_i * 1024
  rescue SystemCallError, IOError
    nil
  end
end
