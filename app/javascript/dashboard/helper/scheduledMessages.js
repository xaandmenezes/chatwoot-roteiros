import { INBOX_TYPES } from 'dashboard/helper/inbox';

export const RECURRENCE_FREQUENCIES = ['daily', 'weekly', 'monthly', 'yearly'];
export const RECURRENCE_MONTHLY_TYPES = ['day_of_month', 'day_of_week'];
export const RECURRENCE_END_TYPES = ['never', 'on_date', 'after_count'];
export const SCHEDULE_SHORTCUT_PRESETS = [
  'in_1_hour',
  'tomorrow_morning',
  'next_monday',
];

const DEFAULT_TIMEZONE = 'UTC';
const pad2 = value => String(value).padStart(2, '0');

export const isValidTimezone = timezone => {
  if (!timezone || typeof timezone !== 'string') return false;
  try {
    Intl.DateTimeFormat(undefined, { timeZone: timezone });
    return true;
  } catch {
    return false;
  }
};

export const resolveAccountTimezone = (metaTimezone, accountTimezone) => {
  if (isValidTimezone(metaTimezone)) return metaTimezone;
  if (isValidTimezone(accountTimezone)) return accountTimezone;
  return DEFAULT_TIMEZONE;
};

export const normalizeLocale = (locale = 'en') => {
  if (!locale || typeof locale !== 'string') return 'en';
  const normalized = locale.replace(/_/g, '-');
  return Intl.DateTimeFormat.supportedLocalesOf([normalized]).length
    ? normalized
    : 'en';
};

export const parseTimestampToDate = value => {
  if (value === null || value === undefined || value === '') return null;
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? null : value;
  }
  if (typeof value === 'number' || /^\d+(\.\d+)?$/.test(String(value).trim())) {
    const numeric = Number(value);
    if (!Number.isFinite(numeric)) return null;
    const ms = numeric >= 1e12 ? numeric : numeric * 1000;
    const date = new Date(ms);
    return Number.isNaN(date.getTime()) ? null : date;
  }
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? null : date;
};

export const getZonedParts = (dateInput, timezone = DEFAULT_TIMEZONE) => {
  const date = parseTimestampToDate(dateInput);
  if (!date) return null;

  const validTimezone = resolveAccountTimezone(timezone);
  const formatter = new Intl.DateTimeFormat('en-CA', {
    timeZone: validTimezone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    second: '2-digit',
    hourCycle: 'h23',
  });

  const parts = formatter.formatToParts(date);
  const map = {};
  parts.forEach(({ type, value }) => {
    if (type !== 'literal') {
      map[type] = Number.parseInt(value, 10);
    }
  });

  return {
    year: map.year,
    month: map.month,
    day: map.day,
    hour: map.hour === 24 ? 0 : map.hour,
    minute: map.minute,
    second: map.second,
  };
};

const getTimezoneOffsetMs = (utcMs, timezone = DEFAULT_TIMEZONE) => {
  const alignedUtcMs = Math.floor(utcMs / 1000) * 1000;
  const parts = getZonedParts(new Date(alignedUtcMs), timezone);
  if (!parts) return 0;

  const zonedAsUtc = Date.UTC(
    parts.year,
    parts.month - 1,
    parts.day,
    parts.hour,
    parts.minute,
    parts.second
  );
  return zonedAsUtc - alignedUtcMs;
};

const formatPartsToDatetimeInput = parts =>
  `${parts.year}-${pad2(parts.month)}-${pad2(parts.day)}T${pad2(parts.hour)}:${pad2(parts.minute)}`;

const formatPartsToDateInput = parts =>
  `${parts.year}-${pad2(parts.month)}-${pad2(parts.day)}`;

export const formatDateTimeInTimezone = (
  unixSeconds,
  timezone = DEFAULT_TIMEZONE,
  locale = 'en'
) => {
  const date = parseTimestampToDate(unixSeconds);
  if (!date) return '';

  const validTimezone = resolveAccountTimezone(timezone);
  const resolvedLocale = normalizeLocale(locale);

  return new Intl.DateTimeFormat(resolvedLocale, {
    timeZone: validTimezone,
    year: 'numeric',
    month: '2-digit',
    day: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
    hourCycle: 'h23',
  }).format(date);
};

export const toAccountDatetimeInput = (
  unixSeconds,
  timezone = DEFAULT_TIMEZONE
) => {
  const parts = getZonedParts(unixSeconds, timezone);
  if (!parts) return '';
  return formatPartsToDatetimeInput(parts);
};

export const fromAccountDatetimeInput = (
  inputStr,
  timezone = DEFAULT_TIMEZONE
) => {
  if (!inputStr || typeof inputStr !== 'string') return null;

  const match = inputStr
    .trim()
    .match(/^(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2})(?::(\d{2}))?$/);
  if (!match) return null;

  const year = Number.parseInt(match[1], 10);
  const month = Number.parseInt(match[2], 10);
  const day = Number.parseInt(match[3], 10);
  const hour = Number.parseInt(match[4], 10);
  const minute = Number.parseInt(match[5], 10);
  const second = Number.parseInt(match[6] || '0', 10);

  if (
    month < 1 ||
    month > 12 ||
    day < 1 ||
    day > 31 ||
    hour > 23 ||
    minute > 59 ||
    second > 59
  ) {
    return null;
  }

  const checkCalendar = new Date(Date.UTC(year, month - 1, day));
  if (
    checkCalendar.getUTCFullYear() !== year ||
    checkCalendar.getUTCMonth() !== month - 1 ||
    checkCalendar.getUTCDate() !== day
  ) {
    return null;
  }

  const validTimezone = resolveAccountTimezone(timezone);
  const targetUtcMs = Date.UTC(year, month - 1, day, hour, minute, second);
  const firstPassMs =
    targetUtcMs - getTimezoneOffsetMs(targetUtcMs, validTimezone);
  const resolvedMs =
    targetUtcMs - getTimezoneOffsetMs(firstPassMs, validTimezone);

  return new Date(resolvedMs).toISOString();
};

const addCalendarDaysToParts = (parts, days) => {
  const calendarDate = new Date(
    Date.UTC(parts.year, parts.month - 1, parts.day + days)
  );
  return {
    year: calendarDate.getUTCFullYear(),
    month: calendarDate.getUTCMonth() + 1,
    day: calendarDate.getUTCDate(),
  };
};

export const buildShortcutDatetime = (
  preset,
  timezone = DEFAULT_TIMEZONE,
  nowDate = new Date()
) => {
  const now = parseTimestampToDate(nowDate) || new Date();
  const validTimezone = resolveAccountTimezone(timezone);

  if (preset === 'in_1_hour') {
    return toAccountDatetimeInput(
      new Date(now.getTime() + 60 * 60 * 1000),
      validTimezone
    );
  }

  const parts = getZonedParts(now, validTimezone);
  if (!parts) return null;

  if (preset === 'tomorrow_morning') {
    const nextDay = addCalendarDaysToParts(parts, 1);
    return formatPartsToDatetimeInput({ ...nextDay, hour: 9, minute: 0 });
  }

  if (preset === 'next_monday') {
    const weekday = new Date(
      Date.UTC(parts.year, parts.month - 1, parts.day)
    ).getUTCDay();
    const daysUntilMonday = (8 - weekday) % 7 || 7;
    const nextMonday = addCalendarDaysToParts(parts, daysUntilMonday);
    return formatPartsToDatetimeInput({ ...nextMonday, hour: 9, minute: 0 });
  }

  return null;
};

export const isFutureInTimezone = (
  inputStr,
  timezone = DEFAULT_TIMEZONE,
  nowDate = new Date()
) => {
  const iso = fromAccountDatetimeInput(inputStr, timezone);
  if (!iso) return false;
  const now = parseTimestampToDate(nowDate) || new Date();
  return Date.parse(iso) > now.getTime();
};

export const getZonedWeekday = (
  referenceDate = new Date(),
  timezone = DEFAULT_TIMEZONE
) => {
  const parts =
    getZonedParts(referenceDate, timezone) ||
    getZonedParts(new Date(), timezone);
  return new Date(Date.UTC(parts.year, parts.month - 1, parts.day)).getUTCDay();
};

export const getZonedDayOfMonth = (
  referenceDate = new Date(),
  timezone = DEFAULT_TIMEZONE
) => {
  const parts =
    getZonedParts(referenceDate, timezone) ||
    getZonedParts(new Date(), timezone);
  return parts.day;
};

export const getZonedWeekOfMonth = (
  referenceDate = new Date(),
  timezone = DEFAULT_TIMEZONE
) => Math.ceil(getZonedDayOfMonth(referenceDate, timezone) / 7);

export const defaultRecurrenceRule = (
  referenceDate = new Date(),
  timezone = DEFAULT_TIMEZONE
) => {
  const validTimezone = resolveAccountTimezone(timezone);
  const parsedReference = parseTimestampToDate(referenceDate) || new Date();
  const parts = getZonedParts(parsedReference, validTimezone);
  const weekday = getZonedWeekday(parsedReference, validTimezone);
  const weekOfMonth = getZonedWeekOfMonth(parsedReference, validTimezone);
  const defaultEndDateParts = addCalendarDaysToParts(parts, 30);

  return {
    frequency: 'weekly',
    interval: 1,
    week_days: [weekday],
    monthly_type: 'day_of_month',
    monthly_week: weekOfMonth,
    monthly_weekday: weekday,
    end_type: 'never',
    end_date: formatPartsToDateInput(defaultEndDateParts),
    end_count: 5,
  };
};

export const buildRecurrenceRule = (
  rawRule = {},
  referenceDate = new Date(),
  timezone = DEFAULT_TIMEZONE
) => {
  const defaults = defaultRecurrenceRule(referenceDate, timezone);
  const frequency = RECURRENCE_FREQUENCIES.includes(rawRule.frequency)
    ? rawRule.frequency
    : defaults.frequency;
  const interval = Math.max(
    1,
    Number.parseInt(rawRule.interval, 10) || defaults.interval
  );
  const endType = RECURRENCE_END_TYPES.includes(rawRule.end_type)
    ? rawRule.end_type
    : defaults.end_type;

  const rule = {
    frequency,
    interval,
    end_type: endType,
  };

  if (frequency === 'weekly') {
    const validDays = Array.isArray(rawRule.week_days)
      ? [
          ...new Set(
            rawRule.week_days
              .map(day => Number.parseInt(day, 10))
              .filter(day => Number.isInteger(day) && day >= 0 && day <= 6)
          ),
        ].sort((a, b) => a - b)
      : [];
    rule.week_days = validDays.length ? validDays : defaults.week_days;
  }

  if (frequency === 'monthly') {
    const monthlyType = RECURRENCE_MONTHLY_TYPES.includes(rawRule.monthly_type)
      ? rawRule.monthly_type
      : defaults.monthly_type;
    rule.monthly_type = monthlyType;

    if (monthlyType === 'day_of_week') {
      const rawWeek = Number.parseInt(rawRule.monthly_week, 10);
      const validWeeks = [1, 2, 3, 4, 5, -1];
      rule.monthly_week = validWeeks.includes(rawWeek)
        ? rawWeek
        : defaults.monthly_week;

      const rawWeekday = Number.parseInt(rawRule.monthly_weekday, 10);
      rule.monthly_weekday =
        Number.isInteger(rawWeekday) && rawWeekday >= 0 && rawWeekday <= 6
          ? rawWeekday
          : defaults.monthly_weekday;
    }
  }

  if (endType === 'on_date' && rawRule.end_date) {
    rule.end_date = String(rawRule.end_date);
  }

  if (endType === 'after_count') {
    rule.end_count = Math.max(
      1,
      Number.parseInt(rawRule.end_count, 10) || defaults.end_count
    );
  }

  return rule;
};

export const filterApprovedWhatsAppTemplates = (templates = []) => {
  if (!Array.isArray(templates)) return [];
  return templates.filter(template => {
    if (!template || !template.name) return false;
    const status = String(template.status || '').toLowerCase();
    if (status && status !== 'approved') return false;
    if (!template.status) return false;
    if (template.category === 'AUTHENTICATION') return false;
    if (String(template.name).startsWith('customer_satisfaction_survey')) {
      return false;
    }
    return true;
  });
};

export const inferTransportFromInbox = (inbox = {}) => {
  const channelType = inbox?.channel_type;
  if (channelType === INBOX_TYPES.API) return 'ryze_api';
  if (channelType === INBOX_TYPES.WHATSAPP) return 'whatsapp_cloud';
  if (!channelType) return 'unknown';
  return String(channelType).split('::').pop().toLowerCase();
};

export const resolveTransportCapabilities = (
  metaCapabilities = null,
  inbox = {},
  templates = []
) => {
  if (
    metaCapabilities &&
    typeof metaCapabilities.approved_templates === 'boolean'
  ) {
    return {
      free_message: metaCapabilities.free_message !== false,
      recurrence: metaCapabilities.recurrence !== false,
      approved_templates: Boolean(metaCapabilities.approved_templates),
      transport: metaCapabilities.transport || inferTransportFromInbox(inbox),
      approved_templates_count: metaCapabilities.approved_templates_count ?? 0,
    };
  }

  const approvedTemplates = filterApprovedWhatsAppTemplates(templates);
  const isWhatsAppCloud = inbox?.channel_type === INBOX_TYPES.WHATSAPP;

  return {
    free_message: true,
    recurrence: true,
    approved_templates: isWhatsAppCloud && approvedTemplates.length > 0,
    transport: inferTransportFromInbox(inbox),
    approved_templates_count: isWhatsAppCloud ? approvedTemplates.length : 0,
  };
};

export const upsertScheduledRecord = (records = [], record = {}) => {
  if (!record?.id) return records;
  const index = records.findIndex(
    item => Number(item.id) === Number(record.id)
  );
  if (index === -1) {
    return [...records, record];
  }
  const updated = [...records];
  updated[index] = { ...updated[index], ...record };
  return updated;
};

export const removeScheduledRecord = (records, id) =>
  (records || []).filter(item => Number(item.id) !== Number(id));
