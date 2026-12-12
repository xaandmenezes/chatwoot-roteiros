export const LEAD_TEMPERATURE_KEY = 'temperatura_lead';

export const LEAD_TEMPERATURE_VALUES = ['morno', 'quente', 'muito quente'];

export const LEAD_TEMPERATURE_META = {
  morno: {
    value: 'morno',
    i18nKey: 'LEAD_TEMPERATURE.VALUES.MORNO',
    icon: 'i-lucide-thermometer',
    badgeClass: 'bg-n-blue-3 text-n-blue-11 border-n-blue-6',
    dotClass: 'bg-n-blue-9',
  },
  quente: {
    value: 'quente',
    i18nKey: 'LEAD_TEMPERATURE.VALUES.QUENTE',
    icon: 'i-lucide-flame',
    badgeClass: 'bg-n-amber-3 text-n-amber-11 border-n-amber-6',
    dotClass: 'bg-n-amber-9',
  },
  'muito quente': {
    value: 'muito quente',
    i18nKey: 'LEAD_TEMPERATURE.VALUES.MUITO_QUENTE',
    icon: 'i-lucide-flame',
    badgeClass: 'bg-n-ruby-3 text-n-ruby-11 border-n-ruby-6',
    dotClass: 'bg-n-ruby-9',
  },
};

export const normalizeLeadTemperature = value => {
  if (typeof value !== 'string') return null;
  const normalized = value.trim().toLowerCase();
  return LEAD_TEMPERATURE_VALUES.includes(normalized) ? normalized : null;
};

export const getLeadTemperatureMeta = value => {
  const normalized = normalizeLeadTemperature(value);
  return normalized ? LEAD_TEMPERATURE_META[normalized] : null;
};

export const LEAD_TEMPERATURE_OPTIONS = LEAD_TEMPERATURE_VALUES.map(
  value => LEAD_TEMPERATURE_META[value]
);
