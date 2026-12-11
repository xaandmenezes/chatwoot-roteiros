<script setup>
import { computed } from 'vue';

import MessageMeta from '../MessageMeta.vue';
import CaptainGenerationDetails from '../CaptainGenerationDetails.vue';
import TranslationToggle from '../TranslationToggle.vue';

import { emitter } from 'shared/helpers/mitt';
import { useMessageContext } from '../provider.js';
import { useI18n } from 'vue-i18n';

import MessageFormatter from 'shared/helpers/MessageFormatter.js';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { CONTENT_TYPES, MESSAGE_VARIANTS, ORIENTATION } from '../constants';
import { isStickerAttachment } from '../helpers/sticker';

const props = defineProps({
  hideMeta: { type: Boolean, default: false },
  transparent: { type: Boolean, default: false },
});

const NON_SCHEDULED_BUBBLE_VARIANTS = [
  MESSAGE_VARIANTS.PRIVATE,
  MESSAGE_VARIANTS.ERROR,
  MESSAGE_VARIANTS.ACTIVITY,
  MESSAGE_VARIANTS.EMAIL,
  MESSAGE_VARIANTS.UNSUPPORTED,
];

const SCHEDULED_BUBBLE_CLASSES =
  'bg-n-teal-4 border border-n-teal-6 text-n-slate-12';

const {
  variant,
  orientation,
  inReplyTo,
  shouldGroupWithNext,
  id,
  isCaptainMessage,
  isDeletedByCustomer,
  isPrivate,
  isScheduled,
  additionalAttributes,
  contentAttributes,
  showingOriginal,
} = useMessageContext();
const { t } = useI18n();

const isScheduledMessage = computed(() => {
  if (isScheduled) return Boolean(isScheduled.value);

  return (
    Boolean(additionalAttributes?.value?.scheduledMessageId) &&
    !isPrivate?.value &&
    !contentAttributes?.value?.deleted
  );
});

const isScheduledBubble = computed(
  () =>
    isScheduledMessage.value &&
    !NON_SCHEDULED_BUBBLE_VARIANTS.includes(variant.value)
);

const metaColorClass = computed(() => {
  if (variant.value === MESSAGE_VARIANTS.PRIVATE) {
    return 'text-n-amber-12/50';
  }
  if (isScheduledBubble.value) {
    return 'text-n-teal-12/75';
  }
  return 'text-n-slate-11';
});

const emailMetaClass = computed(() =>
  variant.value === MESSAGE_VARIANTS.EMAIL ? 'px-3 pb-3' : ''
);

const varaintBaseMap = {
  [MESSAGE_VARIANTS.AGENT]: 'bg-n-solid-blue text-n-slate-12',
  [MESSAGE_VARIANTS.PRIVATE]:
    'bg-n-solid-amber text-n-amber-12 [&_.prosemirror-mention-node]:font-semibold',
  [MESSAGE_VARIANTS.USER]: 'bg-n-slate-4 text-n-slate-12',
  [MESSAGE_VARIANTS.ACTIVITY]: 'bg-n-alpha-1 text-n-slate-11 text-sm',
  [MESSAGE_VARIANTS.BOT]: 'bg-n-solid-iris text-n-slate-12',
  [MESSAGE_VARIANTS.TEMPLATE]: 'bg-n-solid-iris text-n-slate-12',
  [MESSAGE_VARIANTS.ERROR]: 'bg-n-ruby-4 text-n-ruby-12',
  [MESSAGE_VARIANTS.EMAIL]: 'w-full',
  [MESSAGE_VARIANTS.UNSUPPORTED]:
    'bg-n-solid-amber/70 border border-dashed border-n-amber-12 text-n-amber-12',
};

const orientationMap = {
  [ORIENTATION.LEFT]:
    'left-bubble rounded-xl ltr:rounded-bl-sm rtl:rounded-br-sm',
  [ORIENTATION.RIGHT]:
    'right-bubble rounded-xl ltr:rounded-br-sm rtl:rounded-bl-sm',
  [ORIENTATION.CENTER]: 'rounded-md',
};

const flexOrientationClass = computed(() => {
  const map = {
    [ORIENTATION.LEFT]: 'justify-start',
    [ORIENTATION.RIGHT]: 'justify-end',
    [ORIENTATION.CENTER]: 'justify-center',
  };

  return map[orientation.value];
});

const messageClass = computed(() => {
  const baseClass = (() => {
    if (props.transparent) return 'bg-transparent text-n-slate-12';
    if (isDeletedByCustomer.value) return 'bg-n-slate-3 text-n-slate-12';
    if (isScheduledBubble.value) return SCHEDULED_BUBBLE_CLASSES;
    return varaintBaseMap[variant.value];
  })();
  const classToApply = [baseClass];

  if (variant.value !== MESSAGE_VARIANTS.ACTIVITY) {
    classToApply.push(orientationMap[orientation.value]);
  } else {
    classToApply.push('rounded-lg');
  }

  return classToApply;
});

const scrollToMessage = () => {
  emitter.emit(BUS_EVENTS.SCROLL_TO_MESSAGE, {
    messageId: inReplyTo.value.id,
  });
};

const shouldShowMeta = computed(
  () =>
    !props.hideMeta &&
    !shouldGroupWithNext.value &&
    variant.value !== MESSAGE_VARIANTS.ACTIVITY
);

const replyToPreview = computed(() => {
  if (!inReplyTo?.value) return '';

  const { content, contentType, content_type, attachments } = inReplyTo.value;
  const resolvedContentType = contentType ?? content_type;

  if (resolvedContentType === CONTENT_TYPES.STICKER) {
    return t('CHAT_LIST.ATTACHMENTS.sticker.CONTENT');
  }
  if (content) return new MessageFormatter(content).formattedMessage;
  if (attachments?.length) {
    const firstAttachment = attachments[0];
    if (isStickerAttachment(firstAttachment)) {
      return t('CHAT_LIST.ATTACHMENTS.sticker.CONTENT');
    }

    const fileType = firstAttachment.fileType ?? firstAttachment.file_type;

    return t(`CHAT_LIST.ATTACHMENTS.${fileType}.CONTENT`);
  }

  return t('CONVERSATION.REPLY_MESSAGE_NOT_FOUND');
});
</script>

<template>
  <div
    class="text-sm min-w-0"
    :class="[
      messageClass,
      {
        'max-w-lg': variant !== MESSAGE_VARIANTS.EMAIL,
      },
    ]"
  >
    <div
      v-if="inReplyTo"
      class="p-2 mb-2 rounded-lg cursor-pointer bg-n-alpha-black1"
      :class="{ '-mx-1': !transparent }"
      @click="scrollToMessage"
    >
      <div
        v-dompurify-html="replyToPreview"
        class="prose prose-bubble line-clamp-2"
      />
    </div>
    <slot />
    <template v-if="shouldShowMeta">
      <CaptainGenerationDetails
        v-if="isCaptainMessage"
        :message-id="id"
        class="mt-2"
      >
        <TranslationToggle
          :icon="false"
          :showing-original="showingOriginal"
          @toggle="showingOriginal = !showingOriginal"
        />
        <template #meta>
          <MessageMeta
            class="shrink-0 whitespace-nowrap"
            :class="[emailMetaClass, metaColorClass]"
          />
        </template>
      </CaptainGenerationDetails>
      <MessageMeta
        v-else
        :class="[flexOrientationClass, emailMetaClass, metaColorClass]"
        class="mt-2"
      />
    </template>
  </div>
</template>
