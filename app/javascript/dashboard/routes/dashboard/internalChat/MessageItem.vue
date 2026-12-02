<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import MessageFormatter from 'shared/helpers/MessageFormatter';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import PollCard from './PollCard.vue';
import ConversationMentionCard from './ConversationMentionCard.vue';

const props = defineProps({
  message: {
    type: Object,
    required: true,
  },
  currentUserId: {
    type: Number,
    default: null,
  },
  accountId: {
    type: [Number, String],
    default: '',
  },
  showThreadButton: {
    type: Boolean,
    default: true,
  },
});

const emit = defineEmits([
  'reply',
  'edit',
  'delete',
  'toggleReaction',
  'votePoll',
  'withdrawVote',
]);

const QUICK_EMOJIS = ['👍', '❤️', '😂', '🎉', '👀', '✅'];

const { t } = useI18n();

const isEditing = ref(false);
const editContent = ref('');
const showEmojiPicker = ref(false);

const senderName = computed(
  () => props.message.sender?.name || t('INTERNAL_CHAT.MESSAGES.UNKNOWN_USER')
);

const senderAvatar = computed(
  () =>
    props.message.sender?.thumbnail || props.message.sender?.avatar_url || ''
);

const isOwnMessage = computed(
  () =>
    Number(props.message.sender_id || props.message.sender?.id) ===
    Number(props.currentUserId)
);

const formattedTime = computed(() => {
  if (!props.message.created_at) return '';
  const date = new Date(props.message.created_at);
  if (Number.isNaN(date.getTime())) return '';
  return date.toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' });
});

const renderedContent = computed(() => {
  if (!props.message.content) return '';
  return new MessageFormatter(props.message.content).formattedMessage;
});

const groupedReactions = computed(() => {
  const reactions = props.message.reactions || [];
  if (!reactions.length) return [];

  if (typeof reactions[0]?.count === 'number') {
    return reactions;
  }

  const map = new Map();
  reactions.forEach(item => {
    const emoji = item.emoji;
    const entry = map.get(emoji) || {
      emoji,
      count: 0,
      reacted_by_me: false,
    };
    entry.count += 1;
    if (Number(item.user_id) === Number(props.currentUserId)) {
      entry.reacted_by_me = true;
    }
    map.set(emoji, entry);
  });
  return Array.from(map.values());
});

const startEditing = () => {
  editContent.value = props.message.content || '';
  isEditing.value = true;
};

const cancelEditing = () => {
  isEditing.value = false;
  editContent.value = '';
};

const saveEdit = () => {
  const trimmed = editContent.value.trim();
  if (!trimmed) return;
  emit('edit', { messageId: props.message.id, content: trimmed });
  isEditing.value = false;
};

const handleReactionClick = (emoji, reactedByMe) => {
  showEmojiPicker.value = false;
  emit('toggleReaction', {
    messageId: props.message.id,
    emoji,
    reactedByMe,
  });
};

const isImageAttachment = attachment =>
  attachment.content_type?.startsWith('image/') ||
  attachment.file_type === 'image';
</script>

<template>
  <article
    class="group relative flex items-start gap-3 px-4 py-2 hover:bg-n-alpha-1 transition-colors"
  >
    <Avatar
      :name="senderName"
      :src="senderAvatar"
      :size="32"
      rounded-full
      class="mt-0.5 shrink-0"
    />

    <div class="flex-1 min-w-0">
      <div class="flex items-baseline gap-2">
        <span class="text-sm font-semibold text-n-slate-12 truncate">
          {{ senderName }}
        </span>
        <span class="text-xs text-n-slate-10 shrink-0">
          {{ formattedTime }}
        </span>
        <span
          v-if="message.edited_at"
          class="text-xs text-n-slate-10 italic shrink-0"
        >
          {{ t('INTERNAL_CHAT.MESSAGES.EDITED') }}
        </span>
      </div>

      <div v-if="isEditing" class="mt-1.5 flex flex-col gap-2 max-w-xl">
        <textarea
          v-model="editContent"
          rows="2"
          class="w-full rounded-lg border border-n-brand bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none resize-none"
          @keydown.enter.exact.prevent="saveEdit"
          @keydown.esc.prevent="cancelEditing"
        />
        <div class="flex items-center gap-2">
          <Button
            size="xs"
            :label="t('INTERNAL_CHAT.ACTIONS.SAVE')"
            @click="saveEdit"
          />
          <Button
            size="xs"
            variant="ghost"
            color="slate"
            :label="t('INTERNAL_CHAT.ACTIONS.CANCEL')"
            @click="cancelEditing"
          />
        </div>
      </div>

      <div
        v-else-if="renderedContent"
        v-dompurify-html="renderedContent"
        class="mt-0.5 text-sm text-n-slate-12 break-words prose-sm max-w-none"
      />

      <div v-if="message.attachments?.length" class="mt-2 flex flex-wrap gap-2">
        <a
          v-for="attachment in message.attachments"
          :key="attachment.id || attachment.data_url"
          :href="attachment.data_url || attachment.url"
          target="_blank"
          rel="noopener noreferrer"
          class="rounded-lg border border-n-weak bg-n-solid-2 overflow-hidden hover:border-n-brand transition-colors"
        >
          <img
            v-if="isImageAttachment(attachment)"
            :src="attachment.thumb_url || attachment.data_url || attachment.url"
            :alt="attachment.filename || ''"
            class="max-h-48 max-w-xs object-cover"
          />
          <div v-else class="flex items-center gap-2 px-3 py-2 text-xs">
            <Icon icon="i-lucide-paperclip" class="size-3.5 text-n-slate-11" />
            <span class="text-n-slate-12 max-w-[12rem] truncate">
              {{
                attachment.filename || t('INTERNAL_CHAT.MESSAGES.ATTACHMENT')
              }}
            </span>
          </div>
        </a>
      </div>

      <PollCard
        v-if="message.poll"
        :poll="message.poll"
        @vote="
          payload => emit('votePoll', { ...payload, messageId: message.id })
        "
        @withdraw="
          payload => emit('withdrawVote', { ...payload, messageId: message.id })
        "
      />

      <div
        v-if="message.conversation_mentions?.length"
        class="flex flex-col gap-1"
      >
        <ConversationMentionCard
          v-for="mention in message.conversation_mentions"
          :key="mention.display_id || mention.conversation_id"
          :mention="mention"
          :account-id="accountId"
        />
      </div>

      <div
        v-if="groupedReactions.length"
        class="mt-2 flex flex-wrap items-center gap-1.5"
      >
        <button
          v-for="reaction in groupedReactions"
          :key="reaction.emoji"
          type="button"
          class="inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-xs transition-colors"
          :class="
            reaction.reacted_by_me
              ? 'border-n-brand bg-n-brand/10 text-n-brand'
              : 'border-n-weak bg-n-solid-2 text-n-slate-11 hover:bg-n-alpha-2'
          "
          @click="handleReactionClick(reaction.emoji, reaction.reacted_by_me)"
        >
          <span>{{ reaction.emoji }}</span>
          <span>{{ reaction.count }}</span>
        </button>
      </div>

      <button
        v-if="showThreadButton && message.replies_count > 0"
        type="button"
        class="mt-1.5 inline-flex items-center gap-1.5 text-xs font-medium text-n-brand hover:underline"
        @click="emit('reply', message)"
      >
        <Icon icon="i-lucide-message-square-reply" class="size-3.5" />
        <span>
          {{
            t('INTERNAL_CHAT.THREADS.REPLIES_COUNT', {
              count: message.replies_count,
            })
          }}
        </span>
      </button>
    </div>

    <div
      class="opacity-0 group-hover:opacity-100 focus-within:opacity-100 transition-opacity flex items-center gap-0.5 rounded-lg border border-n-weak bg-n-solid-2 px-1 py-0.5 shadow-sm shrink-0"
    >
      <div class="relative">
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-smile-plus"
          @click="showEmojiPicker = !showEmojiPicker"
        />
        <div
          v-if="showEmojiPicker"
          class="absolute end-0 top-full mt-1 z-20 flex items-center gap-1 rounded-lg border border-n-weak bg-n-solid-2 p-1.5 shadow-lg"
        >
          <button
            v-for="emoji in QUICK_EMOJIS"
            :key="emoji"
            type="button"
            class="size-7 flex items-center justify-center rounded hover:bg-n-alpha-2 text-sm"
            @click="handleReactionClick(emoji, false)"
          >
            {{ emoji }}
          </button>
        </div>
      </div>

      <Button
        v-if="showThreadButton"
        size="xs"
        variant="ghost"
        color="slate"
        icon="i-lucide-message-square-reply"
        @click="emit('reply', message)"
      />
      <Button
        v-if="isOwnMessage"
        size="xs"
        variant="ghost"
        color="slate"
        icon="i-lucide-pencil"
        @click="startEditing"
      />
      <Button
        v-if="isOwnMessage"
        size="xs"
        variant="ghost"
        color="ruby"
        icon="i-lucide-trash-2"
        @click="
          emit('delete', {
            messageId: message.id,
            parentId: message.parent_id || null,
          })
        "
      />
    </div>
  </article>
</template>
