import {
  RYZE_EXTERNAL_ERROR_KEYS,
  RYZE_STICKER_ERROR_KEYS,
  getRyzeExternalErrorKey,
  isStickerAttachment,
  isStickerMessage,
  isStickerPreview,
} from '../sticker';

describe('sticker message helpers', () => {
  describe('isStickerAttachment', () => {
    it('detects sticker metadata flags and webp types', () => {
      expect(isStickerAttachment({ meta: { isSticker: true } })).toBe(true);
      expect(isStickerAttachment({ meta: { is_sticker: true } })).toBe(true);
      expect(isStickerAttachment({ contentType: 'image/webp' })).toBe(true);
      expect(isStickerAttachment({ content_type: 'image/webp' })).toBe(true);
      expect(isStickerAttachment({ extension: 'WEBP' })).toBe(true);
    });

    it('returns false for non-sticker attachments', () => {
      expect(isStickerAttachment(null)).toBe(false);
      expect(
        isStickerAttachment({ contentType: 'image/png', extension: 'png' })
      ).toBe(false);
    });
  });

  describe('isStickerMessage', () => {
    const webpAttachment = {
      fileType: 'image',
      contentType: 'image/webp',
      extension: 'webp',
    };

    it('returns false when content is present (e.g. Line markdown stickers)', () => {
      expect(
        isStickerMessage({
          contentType: 'sticker',
          content: '![sticker](https://example.test/sticker.png)',
          attachments: [webpAttachment],
          channelType: 'Channel::Line',
        })
      ).toBe(false);
    });

    it('returns false when attachments are missing, multiple, or non-image', () => {
      expect(
        isStickerMessage({
          contentType: 'sticker',
          content: null,
          attachments: [],
        })
      ).toBe(false);
      expect(
        isStickerMessage({
          contentType: 'sticker',
          content: null,
          attachments: [webpAttachment, webpAttachment],
        })
      ).toBe(false);
      expect(
        isStickerMessage({
          contentType: 'sticker',
          content: null,
          attachments: [{ fileType: 'file', extension: 'webp' }],
        })
      ).toBe(false);
    });

    it('matches explicit sticker contentType or attachment meta regardless of channel', () => {
      expect(
        isStickerMessage({
          contentType: 'sticker',
          content: null,
          attachments: [{ fileType: 'image', extension: 'png' }],
          channelType: 'Channel::WebWidget',
        })
      ).toBe(true);
      expect(
        isStickerMessage({
          contentType: 'text',
          content: null,
          attachments: [{ fileType: 'image', meta: { isSticker: true } }],
          channelType: 'Channel::WebWidget',
        })
      ).toBe(true);
      expect(
        isStickerMessage({
          contentType: 'text',
          content: null,
          attachments: [{ fileType: 'image', meta: { is_sticker: true } }],
          channelType: 'Channel::WebWidget',
        })
      ).toBe(true);
    });

    it('matches webp image attachments on API and WhatsApp channels only', () => {
      expect(
        isStickerMessage({
          contentType: 'text',
          content: null,
          attachments: [webpAttachment],
          channelType: 'Channel::Api',
        })
      ).toBe(true);
      expect(
        isStickerMessage({
          contentType: 'text',
          content: null,
          attachments: [webpAttachment],
          channelType: 'Channel::Whatsapp',
        })
      ).toBe(true);
      expect(
        isStickerMessage({
          contentType: 'text',
          content: null,
          attachments: [webpAttachment],
          channelType: 'Channel::WebWidget',
        })
      ).toBe(false);
    });
  });

  describe('isStickerPreview', () => {
    it('matches sticker content_type and uncaptioned sticker attachments', () => {
      expect(
        isStickerPreview({
          content_type: 'sticker',
          content: '![sticker](https://example.test/s.png)',
        })
      ).toBe(true);
      expect(
        isStickerPreview({
          content_type: 'text',
          content: null,
          attachments: [{ file_type: 'image', meta: { is_sticker: true } }],
        })
      ).toBe(true);
      expect(
        isStickerPreview({
          content_type: 'text',
          content: '',
          attachments: [{ file_type: 'image', content_type: 'image/webp' }],
        })
      ).toBe(true);
      expect(
        isStickerPreview({
          content_type: 'text',
          content: '',
          attachments: [{ file_type: 'image', extension: 'webp' }],
        })
      ).toBe(true);
    });

    it('ignores captioned images and regular photos', () => {
      expect(
        isStickerPreview({
          content_type: 'text',
          content: 'Caption',
          attachments: [{ file_type: 'image', extension: 'webp' }],
        })
      ).toBe(false);
      expect(
        isStickerPreview({
          content_type: 'text',
          content: '',
          attachments: [{ file_type: 'image', extension: 'png' }],
        })
      ).toBe(false);
    });
  });

  describe('Ryze error key mapping', () => {
    it('maps all 5 sticker errors plus delivery unknown/failed', () => {
      expect(Object.keys(RYZE_STICKER_ERROR_KEYS)).toEqual([
        'ryze_sticker_too_large',
        'ryze_image_invalid_sticker',
        'ryze_disconnected',
        'ryze_image_download_failed',
        'ryze_sticker_public_url_unavailable',
      ]);

      expect(Object.keys(RYZE_EXTERNAL_ERROR_KEYS)).toEqual([
        ...Object.keys(RYZE_STICKER_ERROR_KEYS),
        'ryze_delivery_unknown',
        'ryze_delivery_failed',
      ]);

      expect(getRyzeExternalErrorKey('ryze_sticker_too_large')).toBe(
        'CONVERSATION.RYZE_STICKER_ERRORS.TOO_LARGE'
      );
      expect(getRyzeExternalErrorKey('ryze_delivery_unknown')).toBe(
        'CONVERSATION.RYZE_SEND_UNCONFIRMED'
      );
      expect(getRyzeExternalErrorKey('ryze_delivery_failed')).toBe(
        'CONVERSATION.RYZE_SEND_FAILED'
      );
      expect(getRyzeExternalErrorKey('other_error')).toBeNull();
    });
  });
});
