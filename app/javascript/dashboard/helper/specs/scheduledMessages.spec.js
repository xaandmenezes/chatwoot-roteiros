import { describe, it, expect } from 'vitest';
import { INBOX_TYPES } from 'dashboard/helper/inbox';
import {
  resolveAccountTimezone,
  formatDateTimeInTimezone,
  toAccountDatetimeInput,
  fromAccountDatetimeInput,
  buildShortcutDatetime,
  isFutureInTimezone,
  defaultRecurrenceRule,
  buildRecurrenceRule,
  resolveTransportCapabilities,
} from '../scheduledMessages';

describe('scheduledMessages helpers', () => {
  describe('resolveAccountTimezone', () => {
    it('prioritizes metaTimezone, then accountTimezone, then UTC', () => {
      expect(
        resolveAccountTimezone('America/Sao_Paulo', 'America/New_York')
      ).toBe('America/Sao_Paulo');
      expect(resolveAccountTimezone('', 'America/New_York')).toBe(
        'America/New_York'
      );
      expect(resolveAccountTimezone('Invalid/Zone', '')).toBe('UTC');
      expect(resolveAccountTimezone(null, undefined)).toBe('UTC');
    });
  });

  describe('timezone conversions (independent of browser TZ)', () => {
    it('converts unix seconds to datetime-local string in account IANA timezone', () => {
      // 2026-12-03T15:30:00Z -> 12:30 in America/Sao_Paulo (-03:00)
      const unix = Date.UTC(2026, 11, 3, 15, 30, 0) / 1000;
      expect(toAccountDatetimeInput(unix, 'America/Sao_Paulo')).toBe(
        '2026-12-03T12:30'
      );
      // Same instant in Asia/Tokyo (+09:00) is next calendar day 00:30
      expect(toAccountDatetimeInput(unix, 'Asia/Tokyo')).toBe(
        '2026-12-04T00:30'
      );
    });

    it('converts datetime-local wall-clock string in account IANA timezone to ISO8601 UTC', () => {
      expect(
        fromAccountDatetimeInput('2026-12-03T12:30', 'America/Sao_Paulo')
      ).toBe('2026-12-03T15:30:00.000Z');

      // Half-hour offset timezone
      expect(fromAccountDatetimeInput('2026-12-03T18:00', 'Asia/Kolkata')).toBe(
        '2026-12-03T12:30:00.000Z'
      );
    });

    it('handles DST transitions accurately across passes in America/New_York', () => {
      // 2026-03-08 is US spring-forward day (02:00 EST -> 03:00 EDT, UTC-4)
      expect(
        fromAccountDatetimeInput('2026-03-08T03:00', 'America/New_York')
      ).toBe('2026-03-08T07:00:00.000Z');
      // Day before spring-forward is still EST (UTC-5)
      expect(
        fromAccountDatetimeInput('2026-03-07T03:00', 'America/New_York')
      ).toBe('2026-03-07T08:00:00.000Z');
    });

    it('rejects invalid calendar dates and malformed strings', () => {
      expect(
        fromAccountDatetimeInput('2026-02-30T10:00', 'America/Sao_Paulo')
      ).toBeNull();
      expect(fromAccountDatetimeInput('invalid', 'UTC')).toBeNull();
      expect(fromAccountDatetimeInput('', 'UTC')).toBeNull();
    });

    it('formats unix seconds in target timezone and locale', () => {
      const unix = Date.UTC(2026, 11, 3, 15, 30, 0) / 1000;
      expect(formatDateTimeInTimezone(unix, 'America/Sao_Paulo', 'pt_BR')).toBe(
        '03/12/2026, 12:30'
      );
    });
  });

  describe('buildShortcutDatetime', () => {
    it('computes in_1_hour, tomorrow_morning (09:00), and next_monday (09:00) in account timezone', () => {
      // 2026-12-04T01:30:00Z is still Thursday 2026-12-03 22:30 in America/Sao_Paulo (-03:00)
      const now = new Date('2026-12-04T01:30:00Z');

      expect(buildShortcutDatetime('in_1_hour', 'America/Sao_Paulo', now)).toBe(
        '2026-12-03T23:30'
      );
      expect(
        buildShortcutDatetime('tomorrow_morning', 'America/Sao_Paulo', now)
      ).toBe('2026-12-04T09:00');
      // Thursday Dec 3 -> Next Monday is Dec 7
      expect(
        buildShortcutDatetime('next_monday', 'America/Sao_Paulo', now)
      ).toBe('2026-12-07T09:00');
    });

    it('advances 7 days for next_monday when reference date is already Monday', () => {
      // 2026-12-07 is Monday
      const monday = new Date('2026-12-07T15:00:00Z');
      expect(
        buildShortcutDatetime('next_monday', 'America/Sao_Paulo', monday)
      ).toBe('2026-12-14T09:00');
    });
  });

  describe('isFutureInTimezone', () => {
    it('validates future vs past datetimes relative to account timezone', () => {
      const now = new Date('2026-12-03T15:00:00Z'); // 12:00 in Sao Paulo

      expect(
        isFutureInTimezone('2026-12-03T12:05', 'America/Sao_Paulo', now)
      ).toBe(true);
      expect(
        isFutureInTimezone('2026-12-03T11:59', 'America/Sao_Paulo', now)
      ).toBe(false);
    });
  });

  describe('recurrence rule helpers', () => {
    it('builds default recurrence rule in target timezone', () => {
      // 2026-12-03T15:00:00Z -> Thursday (weekday 4), day 3 (week 1) in Sao Paulo
      const ref = new Date('2026-12-03T15:00:00Z');
      const rule = defaultRecurrenceRule(ref, 'America/Sao_Paulo');

      expect(rule).toMatchObject({
        frequency: 'weekly',
        interval: 1,
        week_days: [4],
        monthly_type: 'day_of_month',
        monthly_week: 1,
        monthly_weekday: 4,
        end_type: 'never',
      });
    });

    it('normalizes weekly, monthly day_of_week, and end conditions cleanly', () => {
      const ref = new Date('2026-12-03T15:00:00Z');

      expect(
        buildRecurrenceRule(
          {
            frequency: 'weekly',
            interval: 2,
            week_days: [5, 1, 5],
            end_type: 'after_count',
            end_count: 6,
          },
          ref,
          'America/Sao_Paulo'
        )
      ).toEqual({
        frequency: 'weekly',
        interval: 2,
        week_days: [1, 5],
        end_type: 'after_count',
        end_count: 6,
      });

      expect(
        buildRecurrenceRule(
          {
            frequency: 'monthly',
            interval: 1,
            monthly_type: 'day_of_week',
            monthly_week: -1,
            monthly_weekday: 5,
            end_type: 'on_date',
            end_date: '2027-03-01',
          },
          ref,
          'America/Sao_Paulo'
        )
      ).toEqual({
        frequency: 'monthly',
        interval: 1,
        monthly_type: 'day_of_week',
        monthly_week: -1,
        monthly_weekday: 5,
        end_type: 'on_date',
        end_date: '2027-03-01',
      });
    });
  });

  describe('resolveTransportCapabilities', () => {
    it('respects explicit meta capabilities when available', () => {
      expect(
        resolveTransportCapabilities(
          {
            free_message: true,
            recurrence: true,
            approved_templates: false,
            transport: 'ryze_api',
            approved_templates_count: 0,
          },
          { channel_type: INBOX_TYPES.WHATSAPP },
          [{ name: 'tpl', status: 'approved' }]
        )
      ).toEqual({
        free_message: true,
        recurrence: true,
        approved_templates: false,
        transport: 'ryze_api',
        approved_templates_count: 0,
      });
    });

    it('falls back safely so Channel::Api never exposes approved templates', () => {
      const apiCapabilities = resolveTransportCapabilities(
        null,
        { channel_type: INBOX_TYPES.API },
        [{ name: 'stale_tpl', status: 'approved' }]
      );
      expect(apiCapabilities.approved_templates).toBe(false);
      expect(apiCapabilities.transport).toBe('ryze_api');

      const waCapabilities = resolveTransportCapabilities(
        null,
        { channel_type: INBOX_TYPES.WHATSAPP },
        [{ name: 'promo', status: 'APPROVED' }]
      );
      expect(waCapabilities.approved_templates).toBe(true);
      expect(waCapabilities.approved_templates_count).toBe(1);
    });
  });
});
