<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import MessageItem from './MessageItem.vue';
import MessageComposer from './MessageComposer.vue';

const props = defineProps({
  channel: {
    type: Object,
    required: true,
  },
  messages: {
    type: Array,
    default: () => [],
  },
  hasMoreMessages: {
    type: Boolean,
    default: false,
  },
  isFetchingMessages: {
    type: Boolean,
    default: false,
  },
  isSendingMessage: {
    type: Boolean,
    default: false,
  },
  typingUsers: {
    type: Array,
    default: () => [],
  },
  agents: {
    type: Array,
    default: () => [],
  },
  currentUserId: {
    type: Number,
    default: null,
  },
  accountId: {
    type: [Number, String],
    default: '',
  },
  channelDraft: {
    type: String,
    default: '',
  },
  activeThreadMessage: {
    type: Object,
    default: null,
  },
  threadReplies: {
    type: Array,
    default: () => [],
  },
  threadDraft: {
    type: String,
    default: '',
  },
});

const emit = defineEmits([
  'loadMore',
  'send',
  'editMessage',
  'deleteMessage',
  'toggleReaction',
  'votePoll',
  'withdrawVote',
  'saveDraft',
  'deleteDraft',
  'typing',
  'openMembers',
  'toggleFavorite',
  'toggleMute',
  'joinChannel',
  'leaveChannel',
  'openThread',
  'closeThread',
]);

const { t } = useI18n();

const messageListRef = ref(null);

const channelIcon = computed(() => {
  if (props.channel.channel_type === 'private_channel') return 'i-lucide-lock';
  if (props.channel.channel_type === 'direct_message')
    return 'i-lucide-message-circle';
  return 'i-lucide-hash';
});

const isMember = computed(() => props.channel.is_member !== false);

const typingLabel = computed(() => {
  if (!props.typingUsers.length) return '';
  const names = props.typingUsers.map(user => user.name).join(', ');
  return t('INTERNAL_CHAT.TYPING.INDICATOR', { names });
});

const scrollToBottom = async () => {
  await nextTick();
  if (messageListRef.value) {
    messageListRef.value.scrollTop = messageListRef.value.scrollHeight;
  }
};

watch(
  () => props.messages.length,
  (nextLen, prevLen) => {
    if (nextLen > prevLen) {
      scrollToBottom();
    }
  }
);

watch(
  () => props.channel.id,
  () => {
    scrollToBottom();
  }
);
</script>

<template>
  <div class="flex flex-1 h-full min-w-0 min-h-0 bg-n-surface-1">
    <section class="flex flex-col flex-1 h-full min-w-0 min-h-0">
      <header
        class="flex items-center justify-between gap-3 px-4 h-14 border-b border-n-weak shrink-0"
      >
        <div class="flex items-center gap-2 min-w-0">
          <Icon :icon="channelIcon" class="size-4 text-n-slate-11 shrink-0" />
          <div class="min-w-0 flex flex-col">
            <h2 class="text-sm font-semibold text-n-slate-12 truncate">
              {{ channel.name }}
            </h2>
            <p
              v-if="channel.description"
              class="text-xs text-n-slate-10 truncate"
            >
              {{ channel.description }}
            </p>
          </div>
        </div>

        <div class="flex items-center gap-1 shrink-0">
          <Button
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-users"
            :label="channel.members?.length ?? channel.member_count ?? 0"
            @click="emit('openMembers')"
          />
          <Button
            size="xs"
            variant="ghost"
            :color="channel.favorited ? 'amber' : 'slate'"
            icon="i-lucide-star"
            @click="emit('toggleFavorite')"
          />
          <Button
            size="xs"
            variant="ghost"
            color="slate"
            :icon="channel.muted ? 'i-lucide-bell-off' : 'i-lucide-bell'"
            @click="emit('toggleMute')"
          />
          <Button
            v-if="channel.channel_type !== 'direct_message' && isMember"
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-log-out"
            @click="emit('leaveChannel')"
          />
        </div>
      </header>

      <div
        ref="messageListRef"
        class="flex-1 min-h-0 overflow-y-auto py-3 flex flex-col gap-1"
      >
        <div v-if="hasMoreMessages" class="flex justify-center py-2">
          <Button
            size="xs"
            variant="faded"
            color="slate"
            :is-loading="isFetchingMessages"
            :label="t('INTERNAL_CHAT.MESSAGES.LOAD_MORE')"
            @click="emit('loadMore')"
          />
        </div>

        <div
          v-if="isFetchingMessages && !messages.length"
          class="flex items-center justify-center flex-1"
        >
          <Spinner class="text-n-brand" />
        </div>

        <div
          v-else-if="!messages.length"
          class="flex flex-col items-center justify-center flex-1 text-center p-6 text-n-slate-10 gap-2"
        >
          <Icon :icon="channelIcon" class="size-8" />
          <p class="text-sm font-medium text-n-slate-12">
            {{
              t('INTERNAL_CHAT.MESSAGES.EMPTY_TITLE', { name: channel.name })
            }}
          </p>
          <p class="text-xs">
            {{ t('INTERNAL_CHAT.MESSAGES.EMPTY_DESCRIPTION') }}
          </p>
        </div>

        <MessageItem
          v-for="message in messages"
          :key="message.id || message.echo_id"
          :message="message"
          :current-user-id="currentUserId"
          :account-id="accountId"
          @reply="emit('openThread', $event)"
          @edit="emit('editMessage', $event)"
          @delete="emit('deleteMessage', $event)"
          @toggle-reaction="emit('toggleReaction', $event)"
          @vote-poll="emit('votePoll', $event)"
          @withdraw-vote="emit('withdrawVote', $event)"
        />
      </div>

      <div
        v-if="typingLabel"
        class="px-4 py-1 text-xs text-n-slate-10 italic shrink-0"
      >
        {{ typingLabel }}
      </div>

      <div
        v-if="!isMember && channel.channel_type === 'public_channel'"
        class="border-t border-n-weak bg-n-solid-2 p-4 flex items-center justify-between gap-3 shrink-0"
      >
        <span class="text-sm text-n-slate-11">
          {{ t('INTERNAL_CHAT.CHANNELS.JOIN_PROMPT') }}
        </span>
        <Button
          size="sm"
          :label="t('INTERNAL_CHAT.CHANNELS.JOIN_BUTTON')"
          @click="emit('joinChannel')"
        />
      </div>

      <MessageComposer
        v-else
        :channel-id="channel.id"
        :initial-draft="channelDraft"
        :agents="agents"
        :is-sending="isSendingMessage"
        @send="emit('send', $event)"
        @save-draft="emit('saveDraft', $event)"
        @delete-draft="emit('deleteDraft', $event)"
        @typing="emit('typing', $event)"
      />
    </section>

    <aside
      v-if="activeThreadMessage"
      class="flex flex-col w-full lg:w-96 border-s border-n-weak bg-n-background shrink-0 h-full"
    >
      <header
        class="flex items-center justify-between px-4 h-14 border-b border-n-weak shrink-0"
      >
        <h3 class="text-sm font-semibold text-n-slate-12">
          {{ t('INTERNAL_CHAT.THREADS.TITLE') }}
        </h3>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-x"
          @click="emit('closeThread')"
        />
      </header>

      <div class="flex-1 overflow-y-auto py-3 flex flex-col gap-1">
        <div class="border-b border-n-weak pb-2 mb-2">
          <MessageItem
            :message="activeThreadMessage"
            :current-user-id="currentUserId"
            :account-id="accountId"
            :show-thread-button="false"
            @edit="emit('editMessage', $event)"
            @delete="emit('deleteMessage', $event)"
            @toggle-reaction="emit('toggleReaction', $event)"
            @vote-poll="emit('votePoll', $event)"
            @withdraw-vote="emit('withdrawVote', $event)"
          />
        </div>

        <MessageItem
          v-for="reply in threadReplies"
          :key="reply.id || reply.echo_id"
          :message="reply"
          :current-user-id="currentUserId"
          :account-id="accountId"
          :show-thread-button="false"
          @edit="emit('editMessage', $event)"
          @delete="emit('deleteMessage', $event)"
          @toggle-reaction="emit('toggleReaction', $event)"
          @vote-poll="emit('votePoll', $event)"
          @withdraw-vote="emit('withdrawVote', $event)"
        />
      </div>

      <MessageComposer
        :channel-id="channel.id"
        :parent-id="activeThreadMessage.id"
        :initial-draft="threadDraft"
        :agents="agents"
        :is-sending="isSendingMessage"
        :allow-polls="false"
        @send="emit('send', $event)"
        @save-draft="emit('saveDraft', $event)"
        @delete-draft="emit('deleteDraft', $event)"
        @typing="emit('typing', $event)"
      />
    </aside>
  </div>
</template>
