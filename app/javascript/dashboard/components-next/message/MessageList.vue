<script setup>
import { computed, nextTick, reactive, ref, watch } from 'vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ForwardMessageDialog from 'dashboard/modules/conversations/components/ForwardMessageDialog.vue';
import Message from './Message.vue';
import CampaignMessage from './CampaignMessage.vue';
import HistoricalMediaRetry from './HistoricalMediaRetry.vue';
import { MESSAGE_TYPES } from './constants.js';
import { useCamelCase } from 'dashboard/composables/useTransformKeys';
import { useMapGetter } from 'dashboard/composables/store.js';
import MessageApi from 'dashboard/api/inbox/message.js';
import { useAudioTranscriptions } from 'dashboard/composables/useAudioTranscriptions';
import { isForwardableMessage } from './helpers/forwardEligibility';

/**
 * Props definition for the component
 * @typedef {Object} Props
 * @property {Array} readMessages - Array of read messages
 * @property {Array} unReadMessages - Array of unread messages
 * @property {Number} currentUserId - ID of the current user
 * @property {Boolean} isAnEmailChannel - Whether this is an email channel
 * @property {Object} inboxSupportsReplyTo - Inbox reply support configuration
 * @property {Array} messages - Array of all messages [These are not in camelcase]
 */
const props = defineProps({
  currentUserId: {
    type: Number,
    required: true,
  },
  firstUnreadId: {
    type: Number,
    default: null,
  },
  isAnEmailChannel: {
    type: Boolean,
    default: false,
  },
  inboxSupportsReplyTo: {
    type: Object,
    default: () => ({ incoming: false, outgoing: false }),
  },
  messages: {
    type: Array,
    default: () => [],
  },
  campaignHistory: {
    type: Array,
    default: () => [],
  },
});

const emit = defineEmits(['retry']);

const allMessages = computed(() => {
  return useCamelCase(props.messages, {
    deep: true,
    stopPaths: [
      'content_attributes.translations',
      'content_attributes.whatsapp_flow_response.response_json',
    ],
  });
});

const currentChat = useMapGetter('getSelectedChat');
const inboxGetter = useMapGetter('inboxes/getInbox');
const MAX_MESSAGES = 30;
const selectedIds = ref([]);
const showForward = ref(false);
const actionBar = ref(null);
const selecting = computed(() => selectedIds.value.length > 0);

function clearSelection() {
  selectedIds.value = [];
  showForward.value = false;
}

function toggleSelection(id) {
  if (selectedIds.value.includes(id)) {
    selectedIds.value = selectedIds.value.filter(item => item !== id);
  } else if (selectedIds.value.length < MAX_MESSAGES) {
    selectedIds.value.push(id);
    if (selectedIds.value.length === 1) {
      nextTick(() => actionBar.value?.focus({ preventScroll: true }));
    }
  }
}

watch(() => currentChat.value?.id, clearSelection);
watch(allMessages, messages => {
  if (!selecting.value) return;
  const availableIds = new Set(
    messages
      .filter(message =>
        isForwardableMessage(
          message,
          inboxGetter.value(message.inboxId ?? message.inbox_id) || {}
        )
      )
      .map(message => message.id)
  );
  selectedIds.value = selectedIds.value.filter(id => availableIds.has(id));
});
const getConversationMetadata = useMapGetter(
  'conversationMetadata/getConversationMetadata'
);
const isAudioTranscriptionEnabled = computed(
  () =>
    getConversationMetadata.value?.(currentChat.value?.id)
      ?.ryze_audio_transcription_enabled === true
);
const audioTranscriptions = useAudioTranscriptions({
  conversationId: computed(() => currentChat.value?.id),
  enabled: isAudioTranscriptionEnabled,
  messages: computed(() => props.messages),
});

const currentMessagesWithTranscriptions = computed(() =>
  isAudioTranscriptionEnabled.value
    ? allMessages.value.map(message => ({
        ...message,
        attachments: (message.attachments || []).map(attachment => {
          const transcription = audioTranscriptions.value[attachment.id];
          if (!transcription) return attachment;
          return {
            ...attachment,
            transcriptionStatus: transcription.status,
            transcribedText:
              transcription.status === 'completed'
                ? transcription.text || attachment.transcribedText
                : attachment.transcribedText,
          };
        }),
      }))
    : allMessages.value
);

const timeline = computed(() => {
  const messages = currentMessagesWithTranscriptions.value.map(message => ({
    key: `message-${message.id}`,
    createdAt: message.createdAt,
    message,
  }));
  if (!props.campaignHistory.length) return messages;

  return [
    ...messages,
    ...props.campaignHistory.map(recipient => ({
      key: `campaign-${recipient.id}`,
      createdAt: recipient.sent_at,
      recipient,
    })),
  ].sort((a, b) => a.createdAt - b.createdAt);
});

// Cache for fetched reply messages to avoid duplicate API calls
const fetchedReplyMessages = reactive(new Map());

const isPersistedMessageId = id => Number.isInteger(id) && id > 0;

const resolveReplyUpperCursor = (messageId, parentMessage) => {
  if (
    isPersistedMessageId(parentMessage?.id) &&
    parentMessage.id !== messageId
  ) {
    return parentMessage.id;
  }

  return props.messages?.find(
    msg => isPersistedMessageId(msg?.id) && msg.id !== messageId
  )?.id;
};

/**
 * Fetches a specific message from the API using chronological cursors
 * @param {number} messageId - The ID of the message to fetch
 * @param {number} conversationId - The ID of the conversation
 * @param {Object} parentMessage - The reply message referencing messageId
 * @returns {Promise<Object|null>} - The fetched message or null if not found/error
 */
const fetchReplyMessage = async (messageId, conversationId, parentMessage) => {
  // Return cached result if already fetched
  if (fetchedReplyMessages.has(messageId)) {
    return fetchedReplyMessages.get(messageId);
  }

  try {
    const upperCursor = resolveReplyUpperCursor(messageId, parentMessage);
    const params = upperCursor
      ? { conversationId, after: messageId, before: upperCursor }
      : { conversationId };
    const response = await MessageApi.getPreviousMessages(params);

    const messages = response.data?.payload || [];
    const targetMessage = messages.find(msg => msg.id === messageId);

    if (targetMessage) {
      const camelCaseMessage = useCamelCase(targetMessage);
      fetchedReplyMessages.set(messageId, camelCaseMessage);
      return camelCaseMessage;
    }

    // Cache null result to avoid repeated API calls
    fetchedReplyMessages.set(messageId, null);
    return null;
  } catch (error) {
    fetchedReplyMessages.set(messageId, null);
    return null;
  }
};

const isScheduledMessage = message =>
  Boolean(message.additionalAttributes?.scheduledMessageId) &&
  !message.private &&
  !message.contentAttributes?.deleted;

/**
 * Determines if a message should be grouped with the next message
 * @param {Object} current - Current message
 * @param {Object} next - Next message, absent at a campaign entry or the end
 * @returns {Boolean} - Whether the message should be grouped with next
 */
const shouldGroupWithNext = (current, next) => {
  if (!next || next.status === 'failed') return false;

  const nextSenderId = next.senderId ?? next.sender?.id;
  const currentSenderId = current.senderId ?? current.sender?.id;
  const hasSameSender = nextSenderId === currentSenderId;

  const nextMessageType = next.messageType;
  const currentMessageType = current.messageType;

  const areBothTemplates =
    nextMessageType === MESSAGE_TYPES.TEMPLATE &&
    currentMessageType === MESSAGE_TYPES.TEMPLATE;

  if (!hasSameSender || areBothTemplates) return false;

  if (currentMessageType !== nextMessageType) return false;

  if (isScheduledMessage(current) !== isScheduledMessage(next)) return false;

  // Check if messages are in the same minute by rounding down to nearest minute
  return Math.floor(next.createdAt / 60) === Math.floor(current.createdAt / 60);
};

/**
 * Gets the message that was replied to
 * @param {Object} parentMessage - The message containing the reply reference
 * @returns {Object|null} - The message being replied to, or null if not found
 */
const getInReplyToMessage = parentMessage => {
  if (!parentMessage) return null;

  const inReplyToMessageId =
    parentMessage.contentAttributes?.inReplyTo ??
    parentMessage.content_attributes?.in_reply_to;

  if (!inReplyToMessageId) return null;

  // Try to find in current messages first
  let replyMessage = props.messages?.find(msg => msg.id === inReplyToMessageId);

  // Then try store messages
  if (!replyMessage && currentChat.value?.messages) {
    replyMessage = currentChat.value.messages.find(
      msg => msg.id === inReplyToMessageId
    );
  }

  // Then check fetch cache
  if (!replyMessage && fetchedReplyMessages.has(inReplyToMessageId)) {
    replyMessage = fetchedReplyMessages.get(inReplyToMessageId);
  }

  // If still not found and we have conversation context, fetch it
  if (!replyMessage && currentChat.value?.id) {
    fetchReplyMessage(inReplyToMessageId, currentChat.value.id, parentMessage);
    return null; // Let UI handle loading state
  }

  return replyMessage ? useCamelCase(replyMessage) : null;
};
</script>

<template>
  <ul
    class="px-4 bg-n-surface-1"
    @keydown.esc="!showForward && clearSelection()"
  >
    <slot name="beforeAll" />
    <template v-for="(entry, index) in timeline" :key="entry.key">
      <slot
        v-if="firstUnreadId && entry.message?.id === firstUnreadId"
        name="unreadBadge"
      />
      <CampaignMessage v-if="entry.recipient" :recipient="entry.recipient" />
      <Message
        v-else
        v-bind="entry.message"
        :has-pending-files="!!entry.message.files?.length"
        :is-email-inbox="isAnEmailChannel"
        :in-reply-to="getInReplyToMessage(entry.message)"
        :group-with-next="
          shouldGroupWithNext(entry.message, timeline[index + 1]?.message)
        "
        :inbox-supports-reply-to="inboxSupportsReplyTo"
        :current-user-id="currentUserId"
        :selecting="selecting"
        :selected="selectedIds.includes(entry.message.id)"
        :selection-full="selectedIds.length >= MAX_MESSAGES"
        data-clarity-mask="True"
        @toggle-selection="toggleSelection(entry.message.id)"
        @retry="emit('retry', entry.message.id)"
      />
      <HistoricalMediaRetry
        v-if="
          currentChat?.ryze_history_enabled &&
          entry.message?.historicalMediaPending &&
          !entry.message.contentAttributes?.deleted
        "
        :conversation-id="entry.message.conversationId"
        :message-id="entry.message.id"
      />
    </template>
    <slot name="after" />
    <li
      v-if="selecting"
      ref="actionBar"
      tabindex="-1"
      class="sticky z-10 flex flex-wrap items-center self-center gap-2 p-2 border shadow-lg bottom-2 bg-n-solid-1 border-n-weak rounded-xl text-n-slate-12 focus-visible:border-n-slate-10"
    >
      <Button
        ghost
        slate
        sm
        icon="i-lucide-x"
        :aria-label="$t('CONVERSATION.CONTEXT_MENU.FORWARD.CANCEL')"
        @click="clearSelection"
      />
      <span aria-live="polite" class="text-sm font-medium tabular-nums">
        {{
          $t('CONVERSATION.CONTEXT_MENU.FORWARD.COUNT', {
            count: selectedIds.length,
            max: MAX_MESSAGES,
          })
        }}
      </span>
      <Button
        sm
        icon="i-lucide-forward"
        :label="$t('CONVERSATION.CONTEXT_MENU.FORWARD.CONFIRM')"
        @click="showForward = true"
      />
    </li>
    <ForwardMessageDialog
      v-if="showForward && selecting"
      :conversation-id="currentChat.id"
      :message-id="selectedIds[0]"
      :message-ids="selectedIds"
      @complete="clearSelection"
      @close="showForward = false"
    />
  </ul>
</template>
