require 'rails_helper'

RSpec.describe Stickers::FileInspector do
  def build_png(width: 512, height: 256)
    "\x89PNG\r\n\x1A\n".b + [13].pack('N') + 'IHDR'.b + [width, height].pack('N2') + "\x08\x06\x00\x00\x00".b
  end

  def build_jpeg
    "\xFF\xD8\xFF\xE0\x00\x10JFIF\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00\xFF\xD9".b
  end

  def build_gif(version: 'GIF89a', width: 128, height: 64)
    version.b + [width, height].pack('v2') + "\x00\x00\x00".b
  end

  def build_vp8x(width:, height:, animated: false)
    w = width - 1
    h = height - 1
    flags = animated ? 0x02 : 0x00
    'RIFF'.b + [22].pack('V') + 'WEBPVP8X'.b + [10].pack('V') + [flags, 0, 0, 0].pack('C4') +
      [w & 0xFF, (w >> 8) & 0xFF, (w >> 16) & 0xFF, h & 0xFF, (h >> 8) & 0xFF, (h >> 16) & 0xFF].pack('C6')
  end

  def build_vp8(width:, height:)
    'RIFF'.b + [22].pack('V') + 'WEBPVP8 '.b + [10].pack('V') + "\x00\x00\x00\x9D\x01\x2A".b + [width, height].pack('v2')
  end

  def build_vp8l(width:, height:)
    bits = ((width - 1) & 0x3FFF) | (((height - 1) & 0x3FFF) << 14)
    'RIFF'.b + [17].pack('V') + 'WEBPVP8L'.b + [5].pack('V') + "\x2F".b + [bits].pack('V')
  end

  it 'detects PNG with and without IHDR dimensions' do
    result = described_class.new(StringIO.new(build_png), content_type: 'image/png').perform
    expect(result).to have_attributes(valid: true, content_type: 'image/png', animated: false, width: 512, height: 256)

    short_result = described_class.new(StringIO.new("\x89PNG\r\n\x1A\n".b), content_type: 'image/png').perform
    expect(short_result).to have_attributes(valid: true, content_type: 'image/png', animated: false, width: nil, height: nil)
  end

  it 'detects JPEG and GIF images' do
    jpeg_result = described_class.new(StringIO.new(build_jpeg), content_type: 'image/jpeg').perform
    expect(jpeg_result).to have_attributes(valid: true, content_type: 'image/jpeg', animated: false, width: nil, height: nil)

    gif_result = described_class.new(StringIO.new(build_gif(version: 'GIF87a')), content_type: 'image/gif').perform
    expect(gif_result).to have_attributes(valid: true, content_type: 'image/gif', animated: false, width: 128, height: 64)
  end

  it 'detects WebP VP8X animated and static dimensions' do
    animated = described_class.new(StringIO.new(build_vp8x(width: 512, height: 512, animated: true)), content_type: 'image/webp').perform
    expect(animated).to have_attributes(valid: true, content_type: 'image/webp', animated: true, width: 512, height: 512)

    static = described_class.new(StringIO.new(build_vp8x(width: 320, height: 240, animated: false)), content_type: 'image/webp').perform
    expect(static).to have_attributes(valid: true, content_type: 'image/webp', animated: false, width: 320, height: 240)
  end

  it 'detects WebP VP8 and VP8L dimensions' do
    vp8 = described_class.new(StringIO.new(build_vp8(width: 400, height: 300)), content_type: 'image/webp').perform
    expect(vp8).to have_attributes(valid: true, content_type: 'image/webp', animated: false, width: 400, height: 300)

    vp8l = described_class.new(StringIO.new(build_vp8l(width: 256, height: 128)), content_type: 'image/webp').perform
    expect(vp8l).to have_attributes(valid: true, content_type: 'image/webp', animated: false, width: 256, height: 128)
  end

  it 'rejects truncated or malformed WebP containers' do
    truncated_vp8x = build_vp8x(width: 512, height: 512, animated: true).byteslice(0, 29)
    bad_vp8 = 'RIFF'.b + [22].pack('V') + 'WEBPVP8 '.b + [10].pack('V') + ("\x00".b * 18)
    bad_vp8l = 'RIFF'.b + [17].pack('V') + 'WEBPVP8L'.b + [5].pack('V') + ("\x00".b * 9)
    unknown_chunk = 'RIFF'.b + [22].pack('V') + 'WEBPVPX '.b + ("\x00".b * 14)

    [truncated_vp8x, bad_vp8, bad_vp8l, unknown_chunk].each do |bytes|
      result = described_class.new(StringIO.new(bytes), content_type: 'image/webp').perform
      expect(result.valid).to be(false)
    end
  end

  it 'rejects spoofed content types and non-image bytes' do
    spoofed = described_class.new(StringIO.new(build_png), content_type: 'image/webp').perform
    expect(spoofed.valid).to be(false)

    text_file = described_class.new(StringIO.new('not an image'), content_type: 'image/webp').perform
    expect(text_file.valid).to be(false)
  end

  it 'reads only header bytes and rewinds the IO stream' do
    io = StringIO.new(build_png + ('A'.b * 10_000))
    allow(io).to receive(:read).and_call_original

    result = described_class.new(io, content_type: 'image/png').perform

    expect(result.valid).to be(true)
    expect(io).to have_received(:read).with(described_class::HEADER_BYTES)
    expect(io.pos).to eq(0)
  end

  it 'inspects persisted ActiveStorage blobs using chunk reads and handles missing blobs' do
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new(build_vp8l(width: 512, height: 512)),
                                                  filename: 'sticker.webp', content_type: 'image/webp')

    expect(described_class.new(blob).perform).to have_attributes(valid: true, content_type: 'image/webp', width: 512, height: 512)

    File.delete(ActiveStorage::Blob.service.path_for(blob.key))
    expect(described_class.new(blob).perform.valid).to be(false)
  end
end
