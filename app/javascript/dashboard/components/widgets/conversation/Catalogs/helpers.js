export const createAttemptKey = () =>
  globalThis.crypto?.randomUUID?.() ||
  `catalog-${Date.now()}-${Math.random().toString(36).slice(2)}`;

const SEND_ERROR_CODES = [
  'catalog_archived',
  'catalog_changed',
  'catalog_attempt_mismatch',
];

export const formatUpdatedAt = value => {
  if (!value) return '-';
  return new Intl.DateTimeFormat(undefined, {
    dateStyle: 'medium',
  }).format(new Date(value));
};

export const normalizeSendErrorCode = code =>
  SEND_ERROR_CODES.includes(code) ? code : 'catalog_delivery_failed';
