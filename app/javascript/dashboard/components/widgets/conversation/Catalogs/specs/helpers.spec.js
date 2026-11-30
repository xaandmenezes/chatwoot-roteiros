import {
  createAttemptKey,
  formatUpdatedAt,
  normalizeSendErrorCode,
} from '../helpers';

describe('catalog picker helpers', () => {
  afterEach(() => {
    vi.unstubAllGlobals();
  });

  describe('createAttemptKey', () => {
    it('uses the platform random UUID when available', () => {
      vi.stubGlobal('crypto', { randomUUID: () => 'uuid-1' });

      expect(createAttemptKey()).toBe('uuid-1');
    });

    it('still creates distinct keys when randomUUID is unavailable', () => {
      vi.stubGlobal('crypto', {});

      expect(createAttemptKey()).not.toBe(createAttemptKey());
    });
  });

  describe('normalizeSendErrorCode', () => {
    it('keeps every known conflict code', () => {
      expect(normalizeSendErrorCode('catalog_archived')).toBe(
        'catalog_archived'
      );
      expect(normalizeSendErrorCode('catalog_changed')).toBe('catalog_changed');
      expect(normalizeSendErrorCode('catalog_attempt_mismatch')).toBe(
        'catalog_attempt_mismatch'
      );
    });

    it('maps unknown or missing codes to the generic failure', () => {
      expect(normalizeSendErrorCode('something_else')).toBe(
        'catalog_delivery_failed'
      );
      expect(normalizeSendErrorCode(undefined)).toBe('catalog_delivery_failed');
    });
  });

  describe('formatUpdatedAt', () => {
    it('returns a dash for missing values', () => {
      expect(formatUpdatedAt(null)).toBe('-');
    });

    it('formats a date string', () => {
      expect(formatUpdatedAt('2026-11-30T10:00:00Z')).toContain('2026');
    });
  });
});
