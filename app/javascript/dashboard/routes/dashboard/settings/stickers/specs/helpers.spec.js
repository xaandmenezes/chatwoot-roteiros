import {
  MAX_ANIMATED_WEBP_BYTES,
  MAX_STICKER_BYTES,
  formatUpdatedAt,
  parseWebpHeader,
  validateStickerFile,
} from '../helpers';

const writeUint24LE = (bytes, offset, value) => {
  bytes[offset] = value % 256;
  bytes[offset + 1] = Math.floor(value / 256) % 256;
  bytes[offset + 2] = Math.floor(value / 65536) % 256;
};

const buildWebpBuffer = ({
  fourcc = 'VP8X',
  animated = false,
  width = 512,
  height = 512,
  length = 30,
} = {}) => {
  const bytes = new Uint8Array(length);
  bytes.set([0x52, 0x49, 0x46, 0x46], 0); // RIFF
  bytes.set([0x57, 0x45, 0x42, 0x50], 8); // WEBP
  for (let i = 0; i < 4; i += 1) {
    bytes[12 + i] = fourcc.charCodeAt(i);
  }

  const view = new DataView(bytes.buffer);

  if (fourcc === 'VP8X' && length >= 30) {
    bytes[20] = animated ? 0x02 : 0x00;
    writeUint24LE(bytes, 24, width - 1);
    writeUint24LE(bytes, 27, height - 1);
  } else if (fourcc === 'VP8 ' && length >= 30) {
    bytes[23] = 0x9d;
    bytes[24] = 0x01;
    bytes[25] = 0x2a;
    view.setUint16(26, width, true);
    view.setUint16(28, height, true);
  } else if (fourcc === 'VP8L' && length >= 25) {
    bytes[20] = 0x2f;
    view.setUint32(21, width - 1 + (height - 1) * 16384, true);
  }

  return bytes.buffer;
};

const mockFile = ({
  name = 'sticker.webp',
  type = 'image/webp',
  size = 1024,
  buffer = buildWebpBuffer(),
} = {}) => ({
  name,
  type,
  size,
  slice: () => ({ arrayBuffer: async () => buffer }),
  arrayBuffer: async () => buffer,
});

describe('stickers settings helpers', () => {
  describe('parseWebpHeader', () => {
    it('parses VP8X, VP8, and VP8L dimensions and animation flag', () => {
      expect(
        parseWebpHeader(
          buildWebpBuffer({
            fourcc: 'VP8X',
            animated: true,
            width: 512,
            height: 512,
          })
        )
      ).toEqual({ animated: true, width: 512, height: 512 });

      expect(
        parseWebpHeader(
          buildWebpBuffer({ fourcc: 'VP8 ', width: 320, height: 240 })
        )
      ).toEqual({ animated: false, width: 320, height: 240 });

      expect(
        parseWebpHeader(
          buildWebpBuffer({ fourcc: 'VP8L', width: 400, height: 400 })
        )
      ).toEqual({ animated: false, width: 400, height: 400 });
    });

    it('returns null for non-WebP or truncated buffers', () => {
      expect(parseWebpHeader(new Uint8Array([1, 2, 3]).buffer)).toBeNull();
      expect(
        parseWebpHeader(buildWebpBuffer({ fourcc: 'VP8X', length: 20 }))
      ).toBeNull();
    });
  });

  describe('validateStickerFile', () => {
    it('requires a file and rejects unsupported types or oversized images', async () => {
      expect(await validateStickerFile(null)).toBe('required');
      expect(
        await validateStickerFile(
          mockFile({ name: 'doc.pdf', type: 'application/pdf' })
        )
      ).toBe('invalidType');
      expect(
        await validateStickerFile(
          mockFile({
            name: 'fake.webp',
            type: 'image/webp',
            buffer: new Uint8Array([1, 2, 3, 4]).buffer,
          })
        )
      ).toBe('invalidType');
      expect(
        await validateStickerFile(
          mockFile({
            name: 'big.png',
            type: 'image/png',
            size: MAX_STICKER_BYTES + 1,
          })
        )
      ).toBe('tooLarge');
    });

    it('accepts valid PNG/JPG/GIF and static WebP files', async () => {
      expect(
        await validateStickerFile(
          mockFile({ name: 'ok.png', type: 'image/png', size: 1024 })
        )
      ).toBe('');
      expect(
        await validateStickerFile(
          mockFile({
            name: 'static.webp',
            type: 'image/webp',
            size: 2 * 1024 * 1024,
            buffer: buildWebpBuffer({
              fourcc: 'VP8X',
              animated: false,
              width: 256,
              height: 256,
            }),
          })
        )
      ).toBe('');
    });

    it('enforces 512x512 dimensions and 1 MB max on animated WebP stickers', async () => {
      expect(
        await validateStickerFile(
          mockFile({
            size: 500_000,
            buffer: buildWebpBuffer({
              fourcc: 'VP8X',
              animated: true,
              width: 512,
              height: 512,
            }),
          })
        )
      ).toBe('');

      expect(
        await validateStickerFile(
          mockFile({
            size: 500_000,
            buffer: buildWebpBuffer({
              fourcc: 'VP8X',
              animated: true,
              width: 256,
              height: 512,
            }),
          })
        )
      ).toBe('animatedInvalidDimensions');

      expect(
        await validateStickerFile(
          mockFile({
            size: MAX_ANIMATED_WEBP_BYTES + 1,
            buffer: buildWebpBuffer({
              fourcc: 'VP8X',
              animated: true,
              width: 512,
              height: 512,
            }),
          })
        )
      ).toBe('animatedTooLarge');
    });
  });

  describe('formatUpdatedAt', () => {
    it('formats dates and falls back to a dash', () => {
      expect(formatUpdatedAt(null)).toBe('-');
      expect(formatUpdatedAt('2026-11-30T10:00:00Z')).toContain('2026');
    });
  });
});
