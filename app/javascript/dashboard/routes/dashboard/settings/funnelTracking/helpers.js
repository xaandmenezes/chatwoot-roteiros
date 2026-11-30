export const STAGE_ROLES = Object.freeze([
  'lead',
  'open_quote',
  'converted',
  'lost',
  'other',
]);

export const STAGE_ROLE_BADGE_COLORS = Object.freeze({
  lead: 'slate',
  open_quote: 'amber',
  converted: 'teal',
  lost: 'ruby',
  other: 'blue',
});

export const STAGE_COLOR_OPTIONS = Object.freeze([
  { value: '#3B82F6', key: 'BLUE', dotClass: 'bg-n-blue-9' },
  { value: '#14B8A6', key: 'TEAL', dotClass: 'bg-n-teal-9' },
  { value: '#F59E0B', key: 'AMBER', dotClass: 'bg-n-amber-9' },
  { value: '#E5484D', key: 'RUBY', dotClass: 'bg-n-ruby-9' },
  { value: '#5B5BD6', key: 'IRIS', dotClass: 'bg-n-iris-9' },
  { value: '#8E4EC6', key: 'VIOLET', dotClass: 'bg-n-violet-9' },
  { value: '#64748B', key: 'SLATE', dotClass: 'bg-n-slate-9' },
]);

const COLOR_ALIASES = Object.freeze({
  '#3b82f6': 'bg-n-blue-9',
  '#1f93ff': 'bg-n-blue-9',
  blue: 'bg-n-blue-9',
  '#14b8a6': 'bg-n-teal-9',
  '#10b981': 'bg-n-teal-9',
  '#22c55e': 'bg-n-teal-9',
  teal: 'bg-n-teal-9',
  green: 'bg-n-teal-9',
  '#f59e0b': 'bg-n-amber-9',
  '#eab308': 'bg-n-amber-9',
  amber: 'bg-n-amber-9',
  yellow: 'bg-n-amber-9',
  '#e5484d': 'bg-n-ruby-9',
  '#ef4444': 'bg-n-ruby-9',
  ruby: 'bg-n-ruby-9',
  red: 'bg-n-ruby-9',
  '#5b5bd6': 'bg-n-iris-9',
  '#6366f1': 'bg-n-iris-9',
  iris: 'bg-n-iris-9',
  indigo: 'bg-n-iris-9',
  '#8e4ec6': 'bg-n-violet-9',
  '#8b5cf6': 'bg-n-violet-9',
  violet: 'bg-n-violet-9',
  purple: 'bg-n-violet-9',
  '#64748b': 'bg-n-slate-9',
  slate: 'bg-n-slate-9',
  gray: 'bg-n-slate-9',
});

export const resolveStageDotClass = color => {
  const normalized = String(color || '')
    .trim()
    .toLowerCase();
  return COLOR_ALIASES[normalized] || 'bg-n-slate-9';
};

export const MAPPING_TYPES = Object.freeze([
  'origin',
  'passeio',
  'travel_month',
]);

export const getErrorMessage = (error, fallback) =>
  error?.response?.data?.message ||
  error?.response?.data?.error ||
  error?.message ||
  fallback;
