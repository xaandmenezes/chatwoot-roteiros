import { MAX_PDF_BYTES, formatUpdatedAt, validatePdfFile } from '../helpers';

const pdfFile = (size, name = 'catalog.pdf', type = 'application/pdf') => ({
  name,
  size,
  type,
});

describe('catalogs helpers', () => {
  describe('validatePdfFile', () => {
    it('requires a file', () => {
      expect(validatePdfFile(null)).toBe('required');
    });

    it('rejects non PDF files', () => {
      expect(validatePdfFile(pdfFile(1024, 'photo.png', 'image/png'))).toBe(
        'invalidType'
      );
    });

    it('rejects files over 30MB', () => {
      expect(validatePdfFile(pdfFile(MAX_PDF_BYTES + 1))).toBe('tooLarge');
    });

    it('accepts a PDF within the limit', () => {
      expect(validatePdfFile(pdfFile(MAX_PDF_BYTES))).toBe('');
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
