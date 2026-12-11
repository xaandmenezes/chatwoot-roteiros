<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useExactTimestamp } from 'shared/composables/useExactTimestamp';

import MessageStatus from './MessageStatus.vue';
import Icon from 'next/icon/Icon.vue';
import { useInbox } from 'dashboard/composables/useInbox';
import { useMessageContext } from './provider.js';

import { MESSAGE_STATUS, MESSAGE_TYPES } from './constants';

const exactTimestamp = useExactTimestamp();
const inlineTimestamp = useExactTimestamp({ omitCurrentYear: true });

const {
  isAFacebookInbox,
  isALineChannel,
  isAPIInbox,
  isASmsInbox,
  isATelegramChannel,
  isATwilioChannel,
  isAWebWidgetInbox,
  isAWhatsAppChannel,
  isAnEmailChannel,
  isAnInstagramChannel,
  isATiktokChannel,
} = useInbox();

const {
  status,
  isPrivate,
  isDeletedByCustomer,
  createdAt,
  sourceId,
  messageType,
  additionalAttributes,
  contentAttributes,
} = useMessageContext();
const { t } = useI18n();

const isEdited = computed(
  () => contentAttributes.value?.edited && !contentAttributes.value?.deleted
);

const isScheduled = computed(
  () =>
    Boolean(additionalAttributes?.value?.scheduledMessageId) &&
    !isPrivate?.value &&
    !contentAttributes.value?.deleted
);

const scheduledBadgeClass = computed(() =>
  status.value === MESSAGE_STATUS.FAILED
    ? 'bg-n-ruby-5 text-n-ruby-12'
    : 'bg-n-teal-5 text-n-teal-12'
);

const readableTime = computed(() => inlineTimestamp(createdAt.value));

const exactTime = computed(() => exactTimestamp(createdAt.value));

const showStatusIndicator = computed(() => {
  if (isPrivate.value) return false;
  // Don't show status for failed messages, we already show error message
  if (status.value === MESSAGE_STATUS.FAILED) return false;
  // Don't show status for deleted messages
  if (contentAttributes.value?.deleted) return false;

  if (messageType.value === MESSAGE_TYPES.OUTGOING) return true;
  if (messageType.value === MESSAGE_TYPES.TEMPLATE) return true;

  return false;
});

const isSent = computed(() => {
  if (!showStatusIndicator.value) return false;

  // Messages will be marked as sent for the Email channel if they have a source ID.
  if (isAnEmailChannel.value) return !!sourceId.value;

  if (
    isAWhatsAppChannel.value ||
    isATwilioChannel.value ||
    isAFacebookInbox.value ||
    isASmsInbox.value ||
    isATelegramChannel.value ||
    isAnInstagramChannel.value ||
    isATiktokChannel.value
  ) {
    return sourceId.value && status.value === MESSAGE_STATUS.SENT;
  }

  // API inbox messages use real sent/delivered/read status values from the external system.
  if (isAPIInbox.value) return status.value === MESSAGE_STATUS.SENT;

  // All messages will be mark as sent for the Line channel, as there is no source ID.
  if (isALineChannel.value) return true;

  return false;
});

const isDelivered = computed(() => {
  if (!showStatusIndicator.value) return false;

  if (
    isAWhatsAppChannel.value ||
    isATwilioChannel.value ||
    isASmsInbox.value ||
    isAFacebookInbox.value ||
    isAnInstagramChannel.value ||
    isATiktokChannel.value
  ) {
    return sourceId.value && status.value === MESSAGE_STATUS.DELIVERED;
  }
  // API inbox messages use real delivered status from the external system.
  if (isAPIInbox.value) return status.value === MESSAGE_STATUS.DELIVERED;
  // All messages marked as delivered for the web widget inbox once they are sent.
  if (isAWebWidgetInbox.value) {
    return status.value === MESSAGE_STATUS.SENT;
  }
  if (isALineChannel.value) {
    return status.value === MESSAGE_STATUS.DELIVERED;
  }

  return false;
});

const isRead = computed(() => {
  if (!showStatusIndicator.value) return false;

  if (
    isAWhatsAppChannel.value ||
    isATwilioChannel.value ||
    isAFacebookInbox.value ||
    isAnInstagramChannel.value ||
    isATiktokChannel.value
  ) {
    return sourceId.value && status.value === MESSAGE_STATUS.READ;
  }

  if (isAWebWidgetInbox.value || isAPIInbox.value) {
    return status.value === MESSAGE_STATUS.READ;
  }

  return false;
});

const statusToShow = computed(() => {
  if (isRead.value) return MESSAGE_STATUS.READ;
  if (isDelivered.value) return MESSAGE_STATUS.DELIVERED;
  if (isSent.value) return MESSAGE_STATUS.SENT;

  return MESSAGE_STATUS.PROGRESS;
});
</script>

<template>
  <div class="text-xs flex items-center gap-1.5">
    <span
      v-if="isScheduled"
      v-tooltip.top="{
        content: t('CONVERSATION.SCHEDULED_TOOLTIP'),
        delay: { show: 300, hide: 0 },
      }"
      class="inline-flex items-center gap-1 px-1.5 py-0.5 rounded-full font-medium leading-none"
      :class="scheduledBadgeClass"
      data-test="scheduled-message-indicator"
    >
      <Icon icon="i-lucide-clock" class="size-3 shrink-0" />
      <span>{{ t('CONVERSATION.SCHEDULED') }}</span>
    </span>
    <div class="inline">
      <time
        v-tooltip.top="{
          content: exactTime,
          delay: { show: 500, hide: 0 },
        }"
        class="inline"
      >
        {{ readableTime }}
      </time>
      <span v-if="isDeletedByCustomer" class="ms-1 text-n-ruby-11">
        {{ t('CONVERSATION.DELETED_BY_CUSTOMER') }}
      </span>
      <span
        v-else-if="isEdited"
        class="ms-1"
        :class="
          isScheduled && status !== MESSAGE_STATUS.FAILED
            ? 'text-n-teal-12'
            : 'text-n-blue-12 dark:text-n-blue-11'
        "
      >
        {{ t('CONVERSATION.EDITED') }}
      </span>
    </div>
    <Icon v-if="isPrivate" icon="i-lucide-lock-keyhole" class="size-3" />
    <MessageStatus v-if="showStatusIndicator" :status="statusToShow" />
  </div>
</template>
`
