export const createAttemptKey = () =>
  globalThis.crypto?.randomUUID?.() ||
  `sticker-${Date.now()}-${Math.random().toString(36).slice(2)}`;

const SEND_ERROR_CODES = [
  'sticker_archived',
  'sticker_changed',
  'sticker_attempt_mismatch',
  'sticker_channel_unsupported',
  'sticker_invalid_reply_target',
];

export const formatUpdatedAt = value => {
  if (!value) return '-';
  return new Intl.DateTimeFormat(undefined, {
    dateStyle: 'medium',
  }).format(new Date(value));
};

export const normalizeSendErrorCode = code =>
  SEND_ERROR_CODES.includes(code) ? code : 'sticker_delivery_failed';
