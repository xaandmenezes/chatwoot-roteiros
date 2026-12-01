import {
  createAttemptKey,
  formatUpdatedAt,
  normalizeSendErrorCode,
} from '../helpers';

describe('sticker picker helpers', () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  describe('createAttemptKey', () => {
    it('uses randomUUID when available', () => {
      vi.stubGlobal('crypto', { randomUUID: () => 'uuid-1' });

      expect(createAttemptKey()).toBe('uuid-1');
    });

    it('creates distinct fallback keys when randomUUID is unavailable', () => {
      vi.stubGlobal('crypto', {});

      expect(createAttemptKey()).not.toBe(createAttemptKey());
    });
  });

  describe('normalizeSendErrorCode', () => {
    it('preserves known sticker delivery error codes', () => {
      expect(normalizeSendErrorCode('sticker_archived')).toBe(
        'sticker_archived'
      );
      expect(normalizeSendErrorCode('sticker_changed')).toBe('sticker_changed');
      expect(normalizeSendErrorCode('sticker_attempt_mismatch')).toBe(
        'sticker_attempt_mismatch'
      );
      expect(normalizeSendErrorCode('sticker_channel_unsupported')).toBe(
        'sticker_channel_unsupported'
      );
      expect(normalizeSendErrorCode('sticker_invalid_reply_target')).toBe(
        'sticker_invalid_reply_target'
      );
    });

    it('falls back to generic delivery failure', () => {
      expect(normalizeSendErrorCode('unknown_code')).toBe(
        'sticker_delivery_failed'
      );
      expect(normalizeSendErrorCode(undefined)).toBe('sticker_delivery_failed');
    });
  });

  describe('formatUpdatedAt', () => {
    it('returns a dash for missing values and formats dates', () => {
      expect(formatUpdatedAt(null)).toBe('-');
      expect(formatUpdatedAt('2026-11-30T10:00:00Z')).toContain('2026');
    });
  });
});
