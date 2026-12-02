<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import SearchAPI from 'dashboard/api/search';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import PollCreatorModal from './PollCreatorModal.vue';

const props = defineProps({
  channelId: {
    type: [Number, String],
    required: true,
  },
  parentId: {
    type: [Number, String],
    default: null,
  },
  initialDraft: {
    type: String,
    default: '',
  },
  agents: {
    type: Array,
    default: () => [],
  },
  isSending: {
    type: Boolean,
    default: false,
  },
  allowPolls: {
    type: Boolean,
    default: true,
  },
});
const emit = defineEmits(['send', 'saveDraft', 'deleteDraft', 'typing']);
const DRAFT_DEBOUNCE_MS = 800;
const TYPING_TIMEOUT_MS = 3000;

const { t } = useI18n();

const content = ref(props.initialDraft || '');
const attachments = ref([]);
const fileInputRef = ref(null);
const showPollModal = ref(false);
const isDragging = ref(false);

const mentionMode = ref(null); // 'agent' | 'conversation' | null
const mentionQuery = ref('');
const conversationSuggestions = ref([]);

let draftTimer = null;
let typingTimer = null;
let isTypingActive = false;

watch(
  () => [props.channelId, props.parentId, props.initialDraft],
  ([, , nextDraft]) => {
    content.value = nextDraft || '';
    attachments.value = [];
    mentionMode.value = null;
  }
);

const filteredAgents = computed(() => {
  if (mentionMode.value !== 'agent') return [];
  const q = mentionQuery.value.toLowerCase();
  return props.agents
    .filter(agent => !q || agent.name?.toLowerCase().includes(q))
    .slice(0, 6);
});

const canSend = computed(
  () =>
    !props.isSending &&
    (content.value.trim().length > 0 || attachments.value.length > 0)
);

const clearTyping = () => {
  if (typingTimer) {
    clearTimeout(typingTimer);
    typingTimer = null;
  }
  if (isTypingActive) {
    isTypingActive = false;
    emit('typing', false);
  }
};

const notifyTyping = () => {
  if (!isTypingActive) {
    isTypingActive = true;
    emit('typing', true);
  }
  if (typingTimer) clearTimeout(typingTimer);
  typingTimer = setTimeout(clearTyping, TYPING_TIMEOUT_MS);
};

const scheduleDraftSave = value => {
  if (draftTimer) clearTimeout(draftTimer);
  draftTimer = setTimeout(() => {
    if (value.trim()) {
      emit('saveDraft', { content: value, parentId: props.parentId });
    } else {
      emit('deleteDraft', { parentId: props.parentId });
    }
  }, DRAFT_DEBOUNCE_MS);
};

const searchConversations = async query => {
  if (!query) {
    conversationSuggestions.value = [];
    return;
  }
  try {
    const { data } = await SearchAPI.conversations({ q: query, page: 1 });
    conversationSuggestions.value = (
      data?.payload?.conversations ||
      data?.conversations ||
      []
    ).slice(0, 5);
  } catch {
    conversationSuggestions.value = [];
  }
};

const detectMentionTrigger = text => {
  const agentMatch = text.match(/(?:^|\s)@([\w.-]*)$/);
  if (agentMatch) {
    mentionMode.value = 'agent';
    mentionQuery.value = agentMatch[1];
    return;
  }

  const conversationMatch = text.match(/(?:^|\s)#(\d*)$/);
  if (conversationMatch) {
    mentionMode.value = 'conversation';
    mentionQuery.value = conversationMatch[1];
    searchConversations(conversationMatch[1]);
    return;
  }

  mentionMode.value = null;
  mentionQuery.value = '';
};

const handleInput = () => {
  notifyTyping();
  scheduleDraftSave(content.value);
  detectMentionTrigger(content.value);
};

const insertAgentMention = agent => {
  const mentionText = `[@${agent.name}](mention://user/${agent.id}/${encodeURIComponent(agent.name)}) `;
  content.value = content.value.replace(/(?:^|\s)@[\w.-]*$/, match => {
    const prefix = match.startsWith(' ') ? ' ' : '';
    return `${prefix}${mentionText}`;
  });
  mentionMode.value = null;
};

const insertConversationMention = conversation => {
  const displayId = conversation.display_id || conversation.id;
  content.value = content.value.replace(/(?:^|\s)#\d*$/, match => {
    const prefix = match.startsWith(' ') ? ' ' : '';
    return `${prefix}#${displayId} `;
  });
  mentionMode.value = null;
  conversationSuggestions.value = [];
};

const addFiles = fileList => {
  const nextFiles = Array.from(fileList || []);
  if (!nextFiles.length) return;
  attachments.value = [...attachments.value, ...nextFiles];
};

const handleFileSelect = event => {
  addFiles(event.target.files);
  event.target.value = '';
};

const handlePaste = event => {
  const files = event.clipboardData?.files;
  if (files?.length) {
    addFiles(files);
  }
};

const handleDrop = event => {
  isDragging.value = false;
  addFiles(event.dataTransfer?.files);
};

const removeAttachment = index => {
  attachments.value = attachments.value.filter((_, idx) => idx !== index);
};

const handleSend = () => {
  if (!canSend.value) return;
  if (draftTimer) clearTimeout(draftTimer);
  clearTyping();

  emit('send', {
    content: content.value.trim(),
    parentId: props.parentId,
    attachments: attachments.value,
  });
  emit('deleteDraft', { parentId: props.parentId });

  content.value = '';
  attachments.value = [];
  mentionMode.value = null;
};

const handleCreatePoll = pollPayload => {
  emit('send', {
    content: content.value.trim() || pollPayload.question,
    parentId: props.parentId,
    attachments: [],
    poll: pollPayload,
  });
  content.value = '';
};

onBeforeUnmount(() => {
  if (draftTimer) clearTimeout(draftTimer);
  clearTyping();
});
</script>

<template>
  <div
    class="relative border-t border-n-weak bg-n-surface-1 p-3 shrink-0"
    :class="{ 'ring-2 ring-n-brand': isDragging }"
    @dragover.prevent="isDragging = true"
    @dragleave.prevent="isDragging = false"
    @drop.prevent="handleDrop"
  >
    <div
      v-if="mentionMode === 'agent' && filteredAgents.length"
      class="absolute bottom-full start-3 mb-2 w-64 rounded-xl border border-n-weak bg-n-solid-2 p-1.5 shadow-lg z-30 flex flex-col gap-0.5"
    >
      <button
        v-for="agent in filteredAgents"
        :key="agent.id"
        type="button"
        class="w-full text-start px-2.5 py-1.5 rounded-lg text-sm text-n-slate-12 hover:bg-n-alpha-2 truncate"
        @click="insertAgentMention(agent)"
      >
        {{ `@${agent.name}` }}
      </button>
    </div>

    <div
      v-if="mentionMode === 'conversation' && conversationSuggestions.length"
      class="absolute bottom-full start-3 mb-2 w-72 rounded-xl border border-n-weak bg-n-solid-2 p-1.5 shadow-lg z-30 flex flex-col gap-0.5"
    >
      <button
        v-for="conversation in conversationSuggestions"
        :key="conversation.id"
        type="button"
        class="w-full text-start px-2.5 py-1.5 rounded-lg text-sm text-n-slate-12 hover:bg-n-alpha-2 flex items-center justify-between gap-2"
        @click="insertConversationMention(conversation)"
      >
        <span class="font-medium text-n-brand">
          {{ `#${conversation.display_id || conversation.id}` }}
        </span>
        <span class="text-xs text-n-slate-10 truncate">
          {{ conversation.contact?.name || '' }}
        </span>
      </button>
    </div>

    <div v-if="attachments.length" class="mb-2 flex flex-wrap gap-1.5">
      <div
        v-for="(file, index) in attachments"
        :key="`${file.name}-${index}`"
        class="inline-flex items-center gap-1.5 rounded-lg border border-n-weak bg-n-solid-2 px-2.5 py-1 text-xs text-n-slate-12"
      >
        <Icon icon="i-lucide-paperclip" class="size-3.5 text-n-slate-10" />
        <span class="max-w-[10rem] truncate">{{ file.name }}</span>
        <button
          type="button"
          class="text-n-slate-10 hover:text-n-ruby-11"
          @click="removeAttachment(index)"
        >
          <Icon icon="i-lucide-x" class="size-3" />
        </button>
      </div>
    </div>

    <div
      class="flex flex-col gap-2 rounded-xl border border-n-weak bg-n-solid-1 px-3 py-2 focus-within:border-n-brand"
    >
      <textarea
        v-model="content"
        rows="2"
        class="w-full bg-transparent text-sm text-n-slate-12 placeholder:text-n-slate-10 focus:outline-none resize-none"
        :placeholder="
          parentId
            ? t('INTERNAL_CHAT.COMPOSER.THREAD_PLACEHOLDER')
            : t('INTERNAL_CHAT.COMPOSER.PLACEHOLDER')
        "
        @input="handleInput"
        @paste="handlePaste"
        @keydown.enter.exact.prevent="handleSend"
      />

      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-1">
          <input
            ref="fileInputRef"
            type="file"
            multiple
            class="hidden"
            @change="handleFileSelect"
          />
          <Button
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-paperclip"
            @click="fileInputRef?.click()"
          />
          <Button
            v-if="allowPolls"
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-bar-chart-3"
            @click="showPollModal = true"
          />
        </div>

        <Button
          size="xs"
          icon="i-lucide-send"
          :is-loading="isSending"
          :disabled="!canSend"
          :label="t('INTERNAL_CHAT.COMPOSER.SEND')"
          @click="handleSend"
        />
      </div>
    </div>

    <PollCreatorModal
      :show="showPollModal"
      @close="showPollModal = false"
      @create="handleCreatePoll"
    />
  </div>
</template>
