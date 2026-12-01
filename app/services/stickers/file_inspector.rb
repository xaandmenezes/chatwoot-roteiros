class Stickers::FileInspector
  HEADER_BYTES = 64
  PNG_SIGNATURE = "\x89PNG\r\n\x1A\n".b.freeze
  JPEG_SIGNATURE = "\xFF\xD8\xFF".b.freeze
  GIF_SIGNATURES = %w[GIF87a GIF89a].map(&:b).freeze
  WEBP_VP8_KEYFRAME_SIGNATURE = "\x9D\x01\x2A".b.freeze

  Result = Data.define(:valid, :content_type, :animated, :width, :height)

  def initialize(source, content_type: nil)
    @source = source
    @content_type = content_type
  end

  def perform
    bytes, expected_content_type = extract_source
    return invalid_result if bytes.blank?

    result = detect_format(bytes)
    return invalid_result unless result.valid
    return invalid_result if expected_content_type.present? && result.content_type != expected_content_type

    result
  end

  private

  def extract_source
    case @source
    when ActiveStorage::Attached::Changes::CreateOne then extract_from_create_one(@source)
    when ActiveStorage::Blob then [read_from_blob(@source), @content_type || @source.content_type]
    when Hash then extract_from_hash(@source)
    when Pathname then [@source.open('rb') { |io| read_from_io(io) }, @content_type]
    when String then [@source.b.byteslice(0, HEADER_BYTES), @content_type]
    else extract_from_upload_or_io
    end
  end

  def extract_from_create_one(change)
    expected = @content_type || change.blob.content_type
    bytes = change.blob.persisted? ? read_from_blob(change.blob) : read_from_attachable(change.attachable)
    [bytes, expected]
  end

  def extract_from_hash(hash)
    expected = @content_type || hash[:content_type] || hash['content_type']
    [read_from_io(hash[:io] || hash['io']), expected]
  end

  def extract_from_upload_or_io
    expected = @content_type || (@source.content_type if @source.respond_to?(:content_type))
    io = @source.respond_to?(:tempfile) ? (@source.tempfile || @source) : @source
    [read_from_io(io), expected]
  end

  def read_from_attachable(attachable)
    case attachable
    when Hash
      read_from_io(attachable[:io] || attachable['io'])
    when Pathname
      attachable.open('rb') { |io| read_from_io(io) }
    else
      io = attachable.respond_to?(:tempfile) ? (attachable.tempfile || attachable) : attachable
      read_from_io(io)
    end
  end

  def read_from_blob(blob)
    return ''.b unless blob.persisted? && blob.byte_size.to_i.positive?

    end_byte = [HEADER_BYTES, blob.byte_size].min
    blob.download_chunk(0...end_byte).to_s.b
  rescue ActiveStorage::FileNotFoundError
    ''.b
  end

  def read_from_io(io)
    return ''.b unless io.respond_to?(:read)

    original_pos = safe_pos(io)
    safe_rewind(io)
    (io.read(HEADER_BYTES) || '').b
  ensure
    restore_io_position(io, original_pos)
  end

  def safe_pos(io)
    io.pos if io.respond_to?(:pos)
  rescue IOError, Errno::ESPIPE
    nil
  end

  def safe_rewind(io)
    io.rewind if io.respond_to?(:rewind)
  rescue IOError, Errno::ESPIPE
    nil
  end

  def restore_io_position(io, original_pos)
    if original_pos && io.respond_to?(:pos=)
      io.pos = original_pos
    else
      safe_rewind(io)
    end
  rescue IOError, Errno::ESPIPE
    nil
  end

  def detect_format(bytes)
    if bytes.start_with?(PNG_SIGNATURE)
      inspect_png(bytes)
    elsif bytes.start_with?(JPEG_SIGNATURE)
      Result.new(valid: true, content_type: 'image/jpeg', animated: false, width: nil, height: nil)
    elsif bytes.start_with?(*GIF_SIGNATURES)
      inspect_gif(bytes)
    elsif webp_container?(bytes)
      inspect_webp(bytes)
    else
      invalid_result
    end
  end

  def inspect_png(bytes)
    width, height = if bytes.bytesize >= 24 && bytes.byteslice(12, 4) == 'IHDR'.b
                      bytes.byteslice(16, 8).unpack('N2')
                    else
                      [nil, nil]
                    end
    Result.new(valid: true, content_type: 'image/png', animated: false, width: width, height: height)
  end

  def inspect_gif(bytes)
    width, height = bytes.bytesize >= 10 ? bytes.byteslice(6, 4).unpack('v2') : [nil, nil]
    Result.new(valid: true, content_type: 'image/gif', animated: false, width: width, height: height)
  end

  def webp_container?(bytes)
    bytes.bytesize >= 16 && bytes.byteslice(0, 4) == 'RIFF'.b && bytes.byteslice(8, 4) == 'WEBP'.b
  end

  def inspect_webp(bytes)
    case bytes.byteslice(12, 4)
    when 'VP8X'.b then inspect_webp_vp8x(bytes)
    when 'VP8 '.b then inspect_webp_vp8(bytes)
    when 'VP8L'.b then inspect_webp_vp8l(bytes)
    else invalid_result
    end
  end

  def inspect_webp_vp8x(bytes)
    return invalid_result if bytes.bytesize < 30

    animated = bytes.getbyte(20).anybits?(0x02)
    width = uint24_le(bytes, 24) + 1
    height = uint24_le(bytes, 27) + 1
    Result.new(valid: true, content_type: 'image/webp', animated: animated, width: width, height: height)
  end

  def inspect_webp_vp8(bytes)
    return invalid_result if bytes.bytesize < 30 || bytes.byteslice(23, 3) != WEBP_VP8_KEYFRAME_SIGNATURE

    width = uint16_le(bytes, 26) & 0x3FFF
    height = uint16_le(bytes, 28) & 0x3FFF
    Result.new(valid: true, content_type: 'image/webp', animated: false, width: width, height: height)
  end

  def inspect_webp_vp8l(bytes)
    return invalid_result if bytes.bytesize < 25 || bytes.getbyte(20) != 0x2F

    bits = uint32_le(bytes, 21)
    width = (bits & 0x3FFF) + 1
    height = ((bits >> 14) & 0x3FFF) + 1
    Result.new(valid: true, content_type: 'image/webp', animated: false, width: width, height: height)
  end

  def uint16_le(bytes, offset)
    bytes.byteslice(offset, 2).unpack1('v')
  end

  def uint24_le(bytes, offset)
    bytes.getbyte(offset) | (bytes.getbyte(offset + 1) << 8) | (bytes.getbyte(offset + 2) << 16)
  end

  def uint32_le(bytes, offset)
    bytes.byteslice(offset, 4).unpack1('V')
  end

  def invalid_result
    Result.new(valid: false, content_type: nil, animated: false, width: nil, height: nil)
  end
end
