import { ATTACHMENT_TYPES, CONTENT_TYPES } from '../constants';

export const STICKER_INBOX_CHANNELS = ['Channel::Api', 'Channel::Whatsapp'];

export const RYZE_STICKER_ERROR_KEYS = {
  ryze_sticker_too_large: 'CONVERSATION.RYZE_STICKER_ERRORS.TOO_LARGE',
  ryze_image_invalid_sticker:
    'CONVERSATION.RYZE_STICKER_ERRORS.INVALID_STICKER',
  ryze_disconnected: 'CONVERSATION.RYZE_STICKER_ERRORS.DISCONNECTED',
  ryze_image_download_failed:
    'CONVERSATION.RYZE_STICKER_ERRORS.DOWNLOAD_FAILED',
  ryze_sticker_public_url_unavailable:
    'CONVERSATION.RYZE_STICKER_ERRORS.PUBLIC_URL_UNAVAILABLE',
};

export const RYZE_EXTERNAL_ERROR_KEYS = {
  ...RYZE_STICKER_ERROR_KEYS,
  ryze_delivery_unknown: 'CONVERSATION.RYZE_SEND_UNCONFIRMED',
  ryze_delivery_failed: 'CONVERSATION.RYZE_SEND_FAILED',
};

export const isStickerAttachment = attachment => {
  if (!attachment) return false;

  const contentType = attachment.contentType ?? attachment.content_type;
  const extension = attachment.extension?.toLowerCase();

  return Boolean(
    attachment.meta?.isSticker ||
      attachment.meta?.is_sticker ||
      contentType === 'image/webp' ||
      extension === 'webp'
  );
};

export const isStickerMessage = ({
  contentType,
  content,
  attachments,
  channelType,
} = {}) => {
  if (content) return false;
  if (!Array.isArray(attachments) || attachments.length !== 1) return false;

  const [attachment] = attachments;
  const fileType = attachment?.fileType ?? attachment?.file_type;
  if (fileType !== ATTACHMENT_TYPES.IMAGE) return false;

  if (
    contentType === CONTENT_TYPES.STICKER ||
    attachment.meta?.isSticker ||
    attachment.meta?.is_sticker
  ) {
    return true;
  }

  return (
    STICKER_INBOX_CHANNELS.includes(channelType) &&
    isStickerAttachment(attachment)
  );
};

export const isStickerPreview = message => {
  if (!message) return false;

  const contentType = message.content_type ?? message.contentType;
  if (contentType === CONTENT_TYPES.STICKER) return true;
  if (message.content) return false;

  const { attachments } = message;
  if (!Array.isArray(attachments) || attachments.length !== 1) return false;

  const [attachment] = attachments;
  const fileType = attachment?.file_type ?? attachment?.fileType;

  return fileType === ATTACHMENT_TYPES.IMAGE && isStickerAttachment(attachment);
};

export const getRyzeExternalErrorKey = externalError => {
  if (!externalError) return null;

  return Object.hasOwn(RYZE_EXTERNAL_ERROR_KEYS, externalError)
    ? RYZE_EXTERNAL_ERROR_KEYS[externalError]
    : null;
};
