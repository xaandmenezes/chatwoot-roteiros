export const MAX_STICKER_BYTES = 16 * 1024 * 1024;
export const MAX_ANIMATED_WEBP_BYTES = 1024 * 1024;
export const ANIMATED_WEBP_DIMENSION = 512;
export const ALLOWED_STICKER_ACCEPT = '.png,.jpg,.jpeg,.gif,.webp';

const ALLOWED_STICKER_MIME_TYPES = [
  'image/png',
  'image/jpeg',
  'image/gif',
  'image/webp',
];

const ALLOWED_STICKER_EXTENSIONS = ['.png', '.jpg', '.jpeg', '.gif', '.webp'];
const WEBP_HEADER_BYTES = 64;
const WEBP_DIMENSION_MODULO = 16384; // 14-bit dimension mask (2^14)
const WEBP_ANIMATION_FLAG_BIT = 2;

const matchesAscii = (bytes, offset, text) => {
  for (let i = 0; i < text.length; i += 1) {
    if (bytes[offset + i] !== text.charCodeAt(i)) return false;
  }
  return true;
};

const readUint24LE = (bytes, offset) =>
  bytes[offset] + bytes[offset + 1] * 256 + bytes[offset + 2] * 65536;

export const parseWebpHeader = buffer => {
  if (!buffer) return null;

  const bytes = new Uint8Array(buffer);
  if (bytes.length < 16) return null;
  if (!matchesAscii(bytes, 0, 'RIFF') || !matchesAscii(bytes, 8, 'WEBP')) {
    return null;
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);

  if (matchesAscii(bytes, 12, 'VP8X')) {
    if (bytes.length < 30) return null;
    const animated = Math.floor(bytes[20] / WEBP_ANIMATION_FLAG_BIT) % 2 === 1;
    const width = readUint24LE(bytes, 24) + 1;
    const height = readUint24LE(bytes, 27) + 1;
    return { animated, width, height };
  }

  if (matchesAscii(bytes, 12, 'VP8 ')) {
    if (
      bytes.length < 30 ||
      bytes[23] !== 0x9d ||
      bytes[24] !== 0x01 ||
      bytes[25] !== 0x2a
    ) {
      return null;
    }
    const width = view.getUint16(26, true) % WEBP_DIMENSION_MODULO;
    const height = view.getUint16(28, true) % WEBP_DIMENSION_MODULO;
    return { animated: false, width, height };
  }

  if (matchesAscii(bytes, 12, 'VP8L')) {
    if (bytes.length < 25 || bytes[20] !== 0x2f) return null;
    const bits = view.getUint32(21, true);
    const width = (bits % WEBP_DIMENSION_MODULO) + 1;
    const height =
      (Math.floor(bits / WEBP_DIMENSION_MODULO) % WEBP_DIMENSION_MODULO) + 1;
    return { animated: false, width, height };
  }

  return null;
};

// Returns an i18n error key suffix, or an empty string when the file is valid.
export const validateStickerFile = async file => {
  if (!file) return 'required';

  const name = file.name?.toLowerCase() || '';
  const hasAllowedExt = ALLOWED_STICKER_EXTENSIONS.some(ext =>
    name.endsWith(ext)
  );
  const hasAllowedMime = file.type
    ? ALLOWED_STICKER_MIME_TYPES.includes(file.type)
    : hasAllowedExt;

  if (!hasAllowedMime) return 'invalidType';
  if (file.size > MAX_STICKER_BYTES) return 'tooLarge';

  const isWebp = file.type === 'image/webp' || name.endsWith('.webp');
  if (!isWebp) return '';

  const slice = file.slice ? file.slice(0, WEBP_HEADER_BYTES) : file;
  if (typeof slice.arrayBuffer !== 'function') return 'invalidType';

  const buffer = await slice.arrayBuffer();
  const webpInfo = parseWebpHeader(buffer);
  if (!webpInfo) return 'invalidType';

  if (webpInfo.animated) {
    if (file.size > MAX_ANIMATED_WEBP_BYTES) return 'animatedTooLarge';
    if (
      webpInfo.width !== ANIMATED_WEBP_DIMENSION ||
      webpInfo.height !== ANIMATED_WEBP_DIMENSION
    ) {
      return 'animatedInvalidDimensions';
    }
  }

  return '';
};

export { formatUpdatedAt } from 'dashboard/components/widgets/conversation/Stickers/helpers';
