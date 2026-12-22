import {
  ATTACHMENT_TYPES,
  CONTENT_TYPES,
  MESSAGE_STATUS,
  MESSAGE_TYPES,
} from '../constants';

const FORWARDABLE_ATTACHMENT_TYPES = [
  ATTACHMENT_TYPES.IMAGE,
  ATTACHMENT_TYPES.AUDIO,
  ATTACHMENT_TYPES.VIDEO,
  ATTACHMENT_TYPES.FILE,
];

const FORWARDABLE_STATUSES = [
  MESSAGE_STATUS.SENT,
  MESSAGE_STATUS.DELIVERED,
  MESSAGE_STATUS.READ,
];

export const getMessageDeliveryStatus = message => {
  const additionalAttributes =
    message?.additionalAttributes ?? message?.additional_attributes ?? {};
  const deliveryState =
    additionalAttributes.ryzeOutboundDelivery?.state ??
    additionalAttributes.ryze_outbound_delivery?.state;
  const isWaiting =
    (message?.ryzeDeliveryPending ?? message?.ryze_delivery_pending) ||
    ['queued', 'sending'].includes(deliveryState);

  return isWaiting ? MESSAGE_STATUS.PROGRESS : message?.status;
};

export const isForwardableMessage = (message, inbox = {}) => {
  if (!message || !Number.isInteger(message.id) || message.id <= 0) {
    return false;
  }

  const inboxChannel = inbox?.channel_type ?? inbox?.channelType;
  if (inboxChannel !== 'Channel::Api') return false;

  const messageType = message.messageType ?? message.message_type;
  if (![MESSAGE_TYPES.INCOMING, MESSAGE_TYPES.OUTGOING].includes(messageType)) {
    return false;
  }

  const contentType =
    message.contentType ?? message.content_type ?? CONTENT_TYPES.TEXT;
  if (contentType !== CONTENT_TYPES.TEXT || message.private) return false;

  const contentAttributes =
    message.contentAttributes ?? message.content_attributes ?? {};
  if (contentAttributes.deleted) return false;

  if (!FORWARDABLE_STATUSES.includes(getMessageDeliveryStatus(message))) {
    return false;
  }

  const attachments = Array.isArray(message.attachments)
    ? message.attachments
    : [];
  if (attachments.length > 0) {
    return attachments.every(attachment =>
      FORWARDABLE_ATTACHMENT_TYPES.includes(
        attachment?.fileType ?? attachment?.file_type
      )
    );
  }

  return Boolean(message.content?.toString().trim());
};
