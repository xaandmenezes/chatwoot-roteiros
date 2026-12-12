<script setup>
import {
  computed,
  nextTick,
  onBeforeUnmount,
  onMounted,
  ref,
  useTemplateRef,
  watch,
} from 'vue';
import { useI18n } from 'vue-i18n';
import psrCopilotAPI from 'dashboard/api/psrCopilot';
import {
  isAbortError,
  useAbortableRequest,
} from 'dashboard/composables/useAbortableRequest';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import PsrCopilotMessageCard from './PsrCopilotMessageCard.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  contactId: {
    type: [Number, String],
    default: null,
  },
});

const { t } = useI18n();

const messagesContainer = useTemplateRef('messagesContainer');
const {
  run: runStateRequest,
  abort: abortStateRequest,
  isPending: isLoading,
} = useAbortableRequest();
const {
  run: runSendRequest,
  abort: abortSendRequest,
  isPending: isSending,
} = useAbortableRequest();
const isEnabled = ref(true);
const threads = ref([]);
const selectedThreadId = ref(null);
const contextHints = ref({ contact_dates: {}, has_viari_link: false });
const draftInput = ref('');
const errorMessage = ref('');
const confirmingDeleteThread = ref(false);
let activeToken = 0;

const quickPrompts = computed(() => [
  {
    key: 'summarize_interests',
    icon: 'i-lucide-list-checks',
    label: t('PSR_COPILOT.QUICK_PROMPTS.SUMMARIZE_INTERESTS'),
  },
  {
    key: 'suggest_reply',
    icon: 'i-lucide-message-square-reply',
    label: t('PSR_COPILOT.QUICK_PROMPTS.SUGGEST_REPLY'),
  },
  {
    key: 'extract_travel_dates',
    icon: 'i-lucide-calendar-search',
    label: t('PSR_COPILOT.QUICK_PROMPTS.EXTRACT_TRAVEL_DATES'),
  },
  {
    key: 'shift_handoff',
    icon: 'i-lucide-clipboard-list',
    label: t('PSR_COPILOT.QUICK_PROMPTS.SHIFT_HANDOFF'),
  },
]);

const activeThread = computed(
  () =>
    threads.value.find(thread => thread.id === selectedThreadId.value) || null
);

const activeMessages = computed(() => activeThread.value?.messages || []);

const hasSavedDates = computed(() => {
  const dates = contextHints.value?.contact_dates || {};
  return Boolean(dates.data_de_chegada || dates.fim_da_viagem);
});

const scrollToBottom = async () => {
  await nextTick();
  const container = messagesContainer.value;
  if (container) {
    container.scrollTop = container.scrollHeight;
  }
};

const loadState = async () => {
  const token = activeToken + 1;
  activeToken = token;
  abortSendRequest();
  confirmingDeleteThread.value = false;
  errorMessage.value = '';
  threads.value = [];
  selectedThreadId.value = null;

  try {
    const response = await runStateRequest(signal =>
      psrCopilotAPI.getState(props.conversationId, { signal })
    );
    if (!response || token !== activeToken) return;

    const { data } = response;
    isEnabled.value = data?.enabled !== false;
    threads.value = Array.isArray(data?.threads) ? data.threads : [];
    selectedThreadId.value = threads.value[0]?.id || null;
    contextHints.value = data?.context_hints || {
      contact_dates: {},
      has_viari_link: false,
    };
    await scrollToBottom();
  } catch (error) {
    if (token !== activeToken || isAbortError(error)) return;
    errorMessage.value = t('PSR_COPILOT.ERRORS.LOAD_FAILED');
  }
};

const startNewThread = () => {
  selectedThreadId.value = null;
  confirmingDeleteThread.value = false;
  errorMessage.value = '';
};

const upsertThread = updatedThread => {
  const rest = threads.value.filter(thread => thread.id !== updatedThread.id);
  threads.value = [updatedThread, ...rest];
  selectedThreadId.value = updatedThread.id;
};

const sendPrompt = async ({
  message = '',
  quickAction = null,
  clearDraft = false,
} = {}) => {
  const trimmed = message.trim();
  if ((!trimmed && !quickAction) || isSending.value) return;

  const token = activeToken;
  confirmingDeleteThread.value = false;
  errorMessage.value = '';

  const payload = {
    ...(selectedThreadId.value ? { thread_id: selectedThreadId.value } : {}),
    ...(trimmed ? { message: trimmed } : {}),
    ...(quickAction ? { quick_action: quickAction } : {}),
  };

  try {
    const response = await runSendRequest(signal =>
      psrCopilotAPI.sendMessage(props.conversationId, payload, { signal })
    );
    if (!response || token !== activeToken) return;

    const { data } = response;
    if (data?.thread) {
      upsertThread(data.thread);
    }
    if (clearDraft) {
      draftInput.value = '';
    }
    await scrollToBottom();
  } catch (error) {
    if (token !== activeToken || isAbortError(error)) return;
    const errorCode = error?.response?.data?.error;
    errorMessage.value =
      errorCode === 'not_configured'
        ? t('PSR_COPILOT.ERRORS.NOT_CONFIGURED')
        : error?.response?.data?.message || t('PSR_COPILOT.ERRORS.SEND_FAILED');
  }
};

const handleSubmit = () => {
  sendPrompt({ message: draftInput.value, clearDraft: true });
};

const handleQuickPrompt = prompt => {
  sendPrompt({ quickAction: prompt.key });
};

const handleKeydown = event => {
  if (event.key === 'Enter' && !event.shiftKey) {
    event.preventDefault();
    handleSubmit();
  }
};

const requestDeleteThread = () => {
  if (!selectedThreadId.value || isSending.value) return;
  confirmingDeleteThread.value = true;
};

const cancelDeleteThread = () => {
  confirmingDeleteThread.value = false;
};

const handleDeleteThread = async () => {
  const threadId = selectedThreadId.value;
  if (!threadId || isSending.value) return;

  const token = activeToken;
  confirmingDeleteThread.value = false;
  errorMessage.value = '';
  try {
    await psrCopilotAPI.deleteThread(props.conversationId, threadId);
    if (token !== activeToken) return;

    threads.value = threads.value.filter(thread => thread.id !== threadId);
    selectedThreadId.value = threads.value[0]?.id || null;
  } catch {
    if (token !== activeToken) return;
    errorMessage.value = t('PSR_COPILOT.ERRORS.DELETE_FAILED');
  }
};

watch(selectedThreadId, () => {
  confirmingDeleteThread.value = false;
});

watch(
  () => props.conversationId,
  () => {
    draftInput.value = '';
    confirmingDeleteThread.value = false;
    loadState();
  }
);

onMounted(() => {
  loadState();
});

onBeforeUnmount(() => {
  abortStateRequest();
  abortSendRequest();
});
</script>

<template>
  <div class="flex min-h-0 flex-1 flex-col bg-n-surface-2">
    <div
      class="flex flex-wrap items-center justify-between gap-2 border-b border-n-weak px-3 py-2"
    >
      <div class="flex min-w-0 flex-1 items-center gap-1.5">
        <select
          v-if="threads.length"
          v-model="selectedThreadId"
          data-testid="psr-copilot-thread-select"
          :aria-label="t('PSR_COPILOT.THREAD_SELECTOR_LABEL')"
          class="min-w-0 flex-1 truncate rounded-lg border border-n-weak bg-n-solid-2 px-2 py-1 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
        >
          <option v-for="thread in threads" :key="thread.id" :value="thread.id">
            {{ thread.title }}
          </option>
        </select>
        <span v-else class="truncate text-xs text-n-slate-11">
          {{ t('PSR_COPILOT.SUBTITLE') }}
        </span>
      </div>

      <div class="flex shrink-0 items-center gap-1">
        <template v-if="selectedThreadId && confirmingDeleteThread">
          <Button
            faded
            xs
            ruby
            data-testid="psr-copilot-confirm-delete-thread-btn"
            :label="t('PSR_COPILOT.CONFIRM_DELETE_THREAD')"
            :disabled="isSending"
            @click="handleDeleteThread"
          />
          <Button
            ghost
            xs
            slate
            data-testid="psr-copilot-cancel-delete-thread-btn"
            :label="t('PSR_COPILOT.CANCEL_DELETE_THREAD')"
            :disabled="isSending"
            @click="cancelDeleteThread"
          />
        </template>
        <template v-else>
          <Button
            ghost
            xs
            slate
            icon="i-lucide-plus"
            data-testid="psr-copilot-new-thread-btn"
            :label="t('PSR_COPILOT.NEW_THREAD')"
            :disabled="isSending"
            @click="startNewThread"
          />
          <Button
            v-if="selectedThreadId"
            ghost
            xs
            slate
            icon="i-lucide-trash-2"
            data-testid="psr-copilot-delete-thread-btn"
            :aria-label="t('PSR_COPILOT.DELETE_THREAD')"
            :disabled="isSending"
            @click="requestDeleteThread"
          />
        </template>
      </div>
    </div>

    <div
      v-if="hasSavedDates || contextHints.has_viari_link"
      class="flex flex-wrap items-center gap-1.5 border-b border-n-weak/60 px-3 py-1.5"
    >
      <span
        v-if="hasSavedDates"
        class="inline-flex items-center gap-1 rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-11"
      >
        <span class="i-lucide-calendar size-3" aria-hidden="true" />
        {{ t('PSR_COPILOT.CONTEXT_BADGES.DATES_SAVED') }}
      </span>
      <span
        v-if="contextHints.has_viari_link"
        class="inline-flex items-center gap-1 rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-11"
      >
        <span class="i-lucide-briefcase size-3" aria-hidden="true" />
        {{ t('PSR_COPILOT.CONTEXT_BADGES.VIARI_LINKED') }}
      </span>
    </div>

    <div
      ref="messagesContainer"
      class="flex min-h-0 flex-1 flex-col gap-3 overflow-y-auto p-3"
    >
      <div
        v-if="isLoading"
        class="flex flex-1 flex-col items-center justify-center gap-2 text-xs text-n-slate-11"
      >
        <Spinner class="text-n-brand" />
        <span>{{ t('PSR_COPILOT.LOADING') }}</span>
      </div>

      <div
        v-else-if="!isEnabled"
        data-testid="psr-copilot-not-configured"
        class="rounded-xl border border-n-amber-6 bg-n-amber-2 p-3 text-xs text-n-amber-11"
      >
        {{ t('PSR_COPILOT.ERRORS.NOT_CONFIGURED') }}
      </div>

      <div
        v-else-if="!activeMessages.length"
        data-testid="psr-copilot-empty-state"
        class="flex flex-col gap-3 py-2"
      >
        <div class="flex flex-col gap-1">
          <h3 class="m-0 text-sm font-semibold text-n-slate-12">
            {{ t('PSR_COPILOT.EMPTY_TITLE') }}
          </h3>
          <p class="m-0 text-xs leading-5 text-n-slate-11">
            {{ t('PSR_COPILOT.EMPTY_DESCRIPTION') }}
          </p>
        </div>

        <div class="flex flex-col gap-1.5">
          <span class="text-[11px] font-medium text-n-slate-11">
            {{ t('PSR_COPILOT.QUICK_PROMPTS_LABEL') }}
          </span>
          <Button
            v-for="prompt in quickPrompts"
            :key="prompt.key"
            faded
            sm
            slate
            :icon="prompt.icon"
            :label="prompt.label"
            :data-testid="`psr-copilot-quick-${prompt.key}`"
            :disabled="isSending"
            class="w-full !justify-start text-start"
            @click="handleQuickPrompt(prompt)"
          />
        </div>
      </div>

      <template v-else>
        <PsrCopilotMessageCard
          v-for="msg in activeMessages"
          :key="msg.id"
          :message="msg"
          :conversation-id="conversationId"
          :contact-id="contactId"
        />
      </template>

      <div
        v-if="isSending"
        data-testid="psr-copilot-thinking"
        class="flex items-center gap-2 rounded-xl border border-n-weak bg-n-solid-2 px-3 py-2 text-xs text-n-slate-11"
      >
        <Spinner size="small" class="text-n-brand" />
        <span>{{ t('PSR_COPILOT.THINKING') }}</span>
      </div>

      <div
        v-if="errorMessage"
        data-testid="psr-copilot-error"
        role="alert"
        class="rounded-xl border border-n-ruby-6 bg-n-ruby-2 px-3 py-2 text-xs text-n-ruby-11"
      >
        {{ errorMessage }}
      </div>
    </div>

    <div
      v-if="isEnabled && activeMessages.length"
      class="flex flex-wrap gap-1 border-t border-n-weak/60 px-3 pt-2"
    >
      <Button
        v-for="prompt in quickPrompts"
        :key="prompt.key"
        ghost
        xs
        slate
        :icon="prompt.icon"
        :label="prompt.label"
        :disabled="isSending"
        @click="handleQuickPrompt(prompt)"
      />
    </div>

    <form
      v-if="isEnabled"
      class="flex flex-col gap-2 border-t border-n-weak p-3"
      @submit.prevent="handleSubmit"
    >
      <textarea
        v-model="draftInput"
        data-testid="psr-copilot-input"
        rows="2"
        :disabled="isSending"
        :placeholder="t('PSR_COPILOT.INPUT_PLACEHOLDER')"
        class="w-full resize-none rounded-lg border border-n-weak bg-n-solid-2 px-2.5 py-2 text-xs text-n-slate-12 placeholder:text-n-slate-10 focus:border-n-brand focus:outline-none"
        @keydown="handleKeydown"
      />
      <div class="flex justify-end">
        <Button
          type="submit"
          solid
          xs
          blue
          icon="i-lucide-send"
          data-testid="psr-copilot-send-btn"
          :is-loading="isSending"
          :disabled="isSending || !draftInput.trim()"
          :label="t('PSR_COPILOT.SEND')"
        />
      </div>
    </form>
  </div>
</template>
