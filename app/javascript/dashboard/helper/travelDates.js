export const TRAVEL_START_DATE_KEY = 'data_de_chegada';
export const TRAVEL_END_DATE_KEY = 'fim_da_viagem';

const CALENDAR_DATE_PATTERN =
  /^(\d{4})-(\d{2})-(\d{2})(?:T00:00:00(?:\.000)?Z)?$/;

export const parseTravelDate = rawValue => {
  if (rawValue instanceof Date) {
    return Number.isNaN(rawValue.getTime()) ? null : rawValue;
  }

  if (typeof rawValue !== 'string') {
    return null;
  }

  const trimmed = rawValue.trim();
  if (!trimmed || /^\d+$/.test(trimmed)) {
    return null;
  }

  const calendarMatch = trimmed.match(CALENDAR_DATE_PATTERN);
  if (calendarMatch) {
    const year = Number(calendarMatch[1]);
    const month = Number(calendarMatch[2]);
    const day = Number(calendarMatch[3]);
    const date = new Date(year, month - 1, day);

    if (
      date.getFullYear() !== year ||
      date.getMonth() !== month - 1 ||
      date.getDate() !== day
    ) {
      return null;
    }

    return date;
  }

  const parsed = new Date(trimmed);
  return Number.isNaN(parsed.getTime()) ? null : parsed;
};

export const extractTravelDates = (customAttributes = {}) => {
  const attrs =
    customAttributes && typeof customAttributes === 'object'
      ? customAttributes
      : {};

  const startDate = parseTravelDate(attrs[TRAVEL_START_DATE_KEY]);
  const endDate = parseTravelDate(attrs[TRAVEL_END_DATE_KEY]);

  return {
    startDate,
    endDate,
    hasAny: Boolean(startDate || endDate),
  };
};

export const hasTravelDates = customAttributes =>
  extractTravelDates(customAttributes).hasAny;

export const formatTravelDate = (
  date,
  locale = 'pt-BR',
  { compact = false, includeYear = true } = {}
) => {
  if (!(date instanceof Date) || Number.isNaN(date.getTime())) {
    return '';
  }

  const normalizedLocale = locale ? String(locale).replace(/_/g, '-') : 'pt-BR';
  const options = {
    day: '2-digit',
    month: '2-digit',
    calendar: 'gregory',
  };

  if (includeYear) {
    options.year = compact ? '2-digit' : 'numeric';
  }

  return new Intl.DateTimeFormat(normalizedLocale, options).format(date);
};

export const buildTravelDateParts = (
  customAttributes,
  locale = 'pt-BR',
  { compact = false, referenceYear = new Date().getFullYear() } = {}
) => {
  const { startDate, endDate, hasAny } = extractTravelDates(customAttributes);
  if (!hasAny) {
    return null;
  }

  const presentDates = [startDate, endDate].filter(Boolean);
  const includeYear =
    !compact || presentDates.some(date => date.getFullYear() !== referenceYear);

  let kind = 'end';
  if (startDate && endDate) {
    kind = 'range';
  } else if (startDate) {
    kind = 'start';
  }

  return {
    kind,
    startText: startDate
      ? formatTravelDate(startDate, locale, { compact, includeYear })
      : '',
    endText: endDate
      ? formatTravelDate(endDate, locale, { compact, includeYear })
      : '',
    fullStartText: startDate
      ? formatTravelDate(startDate, locale, {
          compact: false,
          includeYear: true,
        })
      : '',
    fullEndText: endDate
      ? formatTravelDate(endDate, locale, {
          compact: false,
          includeYear: true,
        })
      : '',
  };
};
