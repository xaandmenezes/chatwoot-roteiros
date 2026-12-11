import {
  TRAVEL_START_DATE_KEY,
  TRAVEL_END_DATE_KEY,
  parseTravelDate,
  extractTravelDates,
  hasTravelDates,
  formatTravelDate,
  buildTravelDateParts,
} from '../travelDates';

describe('travelDates helper', () => {
  it('exposes expected Chatwoot custom attribute keys', () => {
    expect(TRAVEL_START_DATE_KEY).toBe('data_de_chegada');
    expect(TRAVEL_END_DATE_KEY).toBe('fim_da_viagem');
  });

  describe('parseTravelDate', () => {
    it('parses UTC timestamps saved by CustomAttribute.vue', () => {
      const parsed = parseTravelDate('2026-12-24T03:00:00.000Z');
      expect(parsed).toBeInstanceOf(Date);
      expect(parsed.getFullYear()).toBe(2026);
      expect(parsed.getMonth()).toBe(11);
      expect(parsed.getDate()).toBe(24);
    });

    it('parses UTC midnight ISO strings as local calendar dates without -1 day shift', () => {
      const parsed = parseTravelDate('2026-12-24T00:00:00.000Z');
      expect(parsed).toBeInstanceOf(Date);
      expect(parsed.getFullYear()).toBe(2026);
      expect(parsed.getMonth()).toBe(11);
      expect(parsed.getDate()).toBe(24);
      expect(parsed.getHours()).toBe(0);
    });

    it('parses YYYY-MM-DD calendar strings', () => {
      const parsed = parseTravelDate('2026-01-09');
      expect(parsed).toBeInstanceOf(Date);
      expect(parsed.getFullYear()).toBe(2026);
      expect(parsed.getMonth()).toBe(0);
      expect(parsed.getDate()).toBe(9);
    });

    it('returns null for empty, numeric, or invalid dates', () => {
      expect(parseTravelDate(null)).toBeNull();
      expect(parseTravelDate(undefined)).toBeNull();
      expect(parseTravelDate('')).toBeNull();
      expect(parseTravelDate('   ')).toBeNull();
      expect(parseTravelDate('12345')).toBeNull();
      expect(parseTravelDate('invalid-date')).toBeNull();
      expect(parseTravelDate('2026-02-30')).toBeNull();
      expect(parseTravelDate('2026-02-30T00:00:00.000Z')).toBeNull();
    });
  });

  describe('extractTravelDates & hasTravelDates', () => {
    it('returns false when custom attributes are missing or invalid', () => {
      expect(hasTravelDates()).toBe(false);
      expect(hasTravelDates(null)).toBe(false);
      expect(hasTravelDates({})).toBe(false);
      expect(
        hasTravelDates({ data_de_chegada: '', fim_da_viagem: 'invalid' })
      ).toBe(false);
    });

    it('returns true when at least one valid travel date exists', () => {
      expect(
        extractTravelDates({ data_de_chegada: '2026-12-24T03:00:00.000Z' })
      ).toMatchObject({
        hasAny: true,
        endDate: null,
      });
      expect(hasTravelDates({ fim_da_viagem: '2026-12-31' })).toBe(true);
    });
  });

  describe('formatTravelDate', () => {
    it('formats dates in pt-BR and en locales', () => {
      const date = parseTravelDate('2026-12-24T00:00:00.000Z');
      expect(formatTravelDate(date, 'pt-BR')).toBe('24/12/2026');
      expect(formatTravelDate(date, 'pt_BR', { includeYear: false })).toBe(
        '24/12'
      );
      expect(
        formatTravelDate(date, 'pt-BR', { compact: true, includeYear: true })
      ).toBe('24/12/26');
      expect(formatTravelDate(date, 'en')).toBe('12/24/2026');
    });

    it('returns empty string for invalid Date values', () => {
      expect(formatTravelDate(null, 'pt-BR')).toBe('');
      expect(formatTravelDate(new Date('invalid'), 'pt-BR')).toBe('');
    });
  });

  describe('buildTravelDateParts', () => {
    it('builds full range parts in panel mode with 4-digit years', () => {
      const parts = buildTravelDateParts(
        {
          data_de_chegada: '2026-12-24T03:00:00.000Z',
          fim_da_viagem: '2026-12-31T03:00:00.000Z',
        },
        'pt-BR'
      );

      expect(parts).toEqual({
        kind: 'range',
        startText: '24/12/2026',
        endText: '31/12/2026',
        fullStartText: '24/12/2026',
        fullEndText: '31/12/2026',
      });
    });

    it('omits year in compact mode when all dates are in referenceYear', () => {
      const parts = buildTravelDateParts(
        {
          data_de_chegada: '2026-12-24T00:00:00.000Z',
          fim_da_viagem: '2026-12-31T00:00:00.000Z',
        },
        'pt-BR',
        { compact: true, referenceYear: 2026 }
      );

      expect(parts).toEqual({
        kind: 'range',
        startText: '24/12',
        endText: '31/12',
        fullStartText: '24/12/2026',
        fullEndText: '31/12/2026',
      });
    });

    it('includes 2-digit year in compact mode when any date differs from referenceYear', () => {
      const parts = buildTravelDateParts(
        {
          data_de_chegada: '2026-12-28T03:00:00.000Z',
          fim_da_viagem: '2027-01-05T03:00:00.000Z',
        },
        'pt-BR',
        { compact: true, referenceYear: 2026 }
      );

      expect(parts).toEqual({
        kind: 'range',
        startText: '28/12/26',
        endText: '05/01/27',
        fullStartText: '28/12/2026',
        fullEndText: '05/01/2027',
      });
    });

    it('handles single-date arrival or departure', () => {
      expect(
        buildTravelDateParts({ data_de_chegada: '2026-12-24' }, 'pt-BR', {
          compact: true,
          referenceYear: 2026,
        })
      ).toEqual({
        kind: 'start',
        startText: '24/12',
        endText: '',
        fullStartText: '24/12/2026',
        fullEndText: '',
      });

      expect(
        buildTravelDateParts({ fim_da_viagem: '2027-01-05' }, 'en')
      ).toEqual({
        kind: 'end',
        startText: '',
        endText: '01/05/2027',
        fullStartText: '',
        fullEndText: '01/05/2027',
      });
    });

    it('returns null when no valid dates are present', () => {
      expect(buildTravelDateParts({}, 'pt-BR')).toBeNull();
    });
  });
});
