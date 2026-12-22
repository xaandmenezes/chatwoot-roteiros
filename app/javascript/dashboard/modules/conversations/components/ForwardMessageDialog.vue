<script setup>
import { computed, nextTick, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import MessageApi from 'dashboard/api/inbox/message';
import { useAlert } from 'dashboard/composables';

const props = defineProps({
  conversationId: { type: Number, required: true },
  messageId: { type: [Number, String], required: true },
  messageIds: { type: Array, default: () => [] },
});
const emit = defineEmits(['close', 'complete']);
const { t } = useI18n();
const dialog = ref(null);
const query = ref('');
const targets = ref([]);
const selected = ref([]);
const results = ref(null);
const searchInput = ref(null);
const resultList = ref(null);
const MAX_TARGETS = 5;
const ids = computed(() =>
  props.messageIds.length ? props.messageIds : [props.messageId]
);
const summary = computed(() =>
  t('CONVERSATION.CONTEXT_MENU.FORWARD.SUMMARY', {
    messages: ids.value.length,
    recipients: selected.value.length,
    max: MAX_TARGETS,
  })
);
const busy = ref(false);
const feedback = ref('');
const SEARCH_DELAY_MS = 300;
const MIN_LENGTH = 2;

onMounted(() => {
  dialog.value.open();
  nextTick(() => searchInput.value?.focus());
});

function isSelected(target) {
  return selected.value.some(item => item.contact_id === target.contact_id);
}

function toggle(target) {
  if (isSelected(target)) {
    selected.value = selected.value.filter(
      item => item.contact_id !== target.contact_id
    );
  } else if (selected.value.length < MAX_TARGETS) {
    selected.value.push(target);
  }
}

function label(target) {
  if (target.contact_inbox_id) {
    return target.group
      ? t('CONVERSATION.CONTEXT_MENU.FORWARD.NEW_GROUP', target)
      : t('CONVERSATION.CONTEXT_MENU.FORWARD.NEW_CONTACT', target);
  }
  return target.group
    ? t('CONVERSATION.CONTEXT_MENU.FORWARD.GROUP', target)
    : t('CONVERSATION.CONTEXT_MENU.FORWARD.CONTACT', target);
}

function close() {
  if (results.value) emit('complete');
  emit('close');
}

watch(query, (value, _, onCleanup) => {
  targets.value = [];
  feedback.value = '';
  if (value.trim().length < MIN_LENGTH) return;

  feedback.value = t('CONVERSATION.CONTEXT_MENU.FORWARD.SEARCHING');
  let active = true;
  const searchTerm = value.trim();
  const timer = setTimeout(async () => {
    try {
      const { data } = await MessageApi.forwardTargets(
        props.conversationId,
        props.messageId,
        searchTerm
      );
      if (!active) return;
      targets.value = data;
      feedback.value = data.length
        ? ''
        : t('CONVERSATION.CONTEXT_MENU.FORWARD.EMPTY');
    } catch {
      if (active)
        feedback.value = t('CONVERSATION.CONTEXT_MENU.FORWARD.SEARCH_ERROR');
    }
  }, SEARCH_DELAY_MS);
  onCleanup(() => {
    active = false;
    clearTimeout(timer);
  });
});

async function forward() {
  if (!selected.value.length || busy.value || results.value) return;
  busy.value = true;
  feedback.value = '';
  try {
    if (ids.value.length === 1 && selected.value.length === 1) {
      const response = await MessageApi.forward(
        props.conversationId,
        props.messageId,
        selected.value[0]
      );
      const payload = response?.data;
      if (
        payload &&
        typeof payload === 'object' &&
        Object.hasOwn(payload, 'accepted')
      ) {
        const valid =
          Number.isInteger(payload.accepted) &&
          payload.accepted >= 0 &&
          payload.accepted <= 1;
        if (!valid || payload.accepted === 0) {
          results.value = [
            {
              target: selected.value[0],
              accepted: valid ? payload.accepted : undefined,
            },
          ];
          nextTick(() => resultList.value?.focus());
        } else {
          useAlert(t('CONVERSATION.CONTEXT_MENU.FORWARD.SUCCESS'));
          emit('complete');
          dialog.value?.close();
        }
      } else {
        useAlert(t('CONVERSATION.CONTEXT_MENU.FORWARD.SUCCESS'));
        emit('complete');
        dialog.value?.close();
      }
    } else {
      const { data } = await MessageApi.forwardBatch(
        props.conversationId,
        ids.value,
        selected.value
      );
      const returned = Array.isArray(data?.results) ? data.results : [];
      results.value = selected.value.map(target => {
        const row = returned.filter(
          item => item.contact_id === target.contact_id
        );
        const valid =
          row.length === 1 &&
          Number.isInteger(row[0].accepted) &&
          row[0].accepted >= 0 &&
          row[0].accepted <= ids.value.length;
        return {
          target,
          accepted: valid ? row[0].accepted : undefined,
        };
      });
      nextTick(() => resultList.value?.focus());
    }
  } catch {
    feedback.value = t('CONVERSATION.CONTEXT_MENU.FORWARD.ERROR');
  } finally {
    busy.value = false;
  }
}
</script>

<template>
  <Dialog
    ref="dialog"
    type="edit"
    :title="t('CONVERSATION.CONTEXT_MENU.FORWARD.TITLE')"
    :confirm-button-label="t('CONVERSATION.CONTEXT_MENU.FORWARD.CONFIRM')"
    :disable-confirm-button="!selected.length || busy || !!results"
    :show-confirm-button="!results"
    :cancel-button-label="
      results
        ? t('CONVERSATION.CONTEXT_MENU.FORWARD.CLOSE')
        : t('CONVERSATION.CONTEXT_MENU.FORWARD.CANCEL')
    "
    overflow-y-auto
    :disable-close="busy"
    :is-loading="busy"
    @confirm="forward"
    @close="close"
  >
    <div
      v-if="results"
      ref="resultList"
      tabindex="-1"
      role="status"
      class="flex flex-col gap-2"
    >
      <p class="text-sm text-n-slate-11">
        {{ t('CONVERSATION.CONTEXT_MENU.FORWARD.RECEIPT') }}
      </p>
      <div
        v-for="row in results"
        :key="row.target.contact_id"
        class="flex flex-wrap items-center justify-between gap-2 p-3 border rounded-lg border-n-weak"
      >
        <span class="text-sm font-medium break-words">{{
          label(row.target)
        }}</span>
        <span
          class="text-sm"
          :class="{
            'text-n-teal-11': row.accepted === ids.length,
            'text-n-amber-11': row.accepted > 0 && row.accepted < ids.length,
            'text-n-ruby-11': row.accepted === 0,
            'text-n-slate-11': row.accepted === undefined,
          }"
        >
          {{
            row.accepted === undefined
              ? t('CONVERSATION.CONTEXT_MENU.FORWARD.UNKNOWN')
              : t('CONVERSATION.CONTEXT_MENU.FORWARD.RESULT', {
                  count: row.accepted,
                  total: ids.length,
                })
          }}
        </span>
      </div>
    </div>
    <fieldset v-else class="flex flex-col min-w-0 gap-3" :disabled="busy">
      <label
        class="flex items-center gap-2 px-3 border rounded-lg bg-n-solid-1 border-n-weak focus-within:border-n-slate-10"
      >
        <span
          aria-hidden="true"
          class="shrink-0 size-4 i-lucide-search text-n-slate-10"
        />
        <input
          ref="searchInput"
          v-model="query"
          type="search"
          maxlength="100"
          :aria-label="t('CONVERSATION.CONTEXT_MENU.FORWARD.SEARCH')"
          :placeholder="t('CONVERSATION.CONTEXT_MENU.FORWARD.SEARCH')"
          class="w-full min-w-0 !m-0 !border-0 !shadow-none !bg-transparent"
          @keydown.enter.prevent
        />
      </label>
      <div v-if="selected.length" class="flex flex-wrap gap-1">
        <button
          v-for="target in selected"
          :key="target.contact_id"
          type="button"
          class="inline-flex w-max shrink-0 items-center max-w-full gap-1 px-2 py-1 text-xs rounded-full bg-n-alpha-2 text-n-slate-12 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
          :aria-label="
            t('CONVERSATION.CONTEXT_MENU.FORWARD.REMOVE', {
              name: label(target),
            })
          "
          @click="toggle(target)"
        >
          <span class="truncate">{{ label(target) }}</span>
          <span class="shrink-0 size-3.5 i-lucide-x" aria-hidden="true" />
        </button>
      </div>
      <div class="flex flex-col gap-1 overflow-y-auto max-h-64">
        <label
          v-for="target in targets"
          :key="target.id ?? `new-${target.contact_inbox_id}`"
          class="flex items-center gap-3 p-3 text-sm border rounded-lg focus-within:border-n-slate-10"
          :class="[
            isSelected(target)
              ? 'border-n-brand bg-n-brand/10'
              : 'border-n-weak hover:bg-n-alpha-1',
            selected.length >= MAX_TARGETS && !isSelected(target)
              ? 'opacity-60 cursor-not-allowed'
              : 'cursor-pointer',
          ]"
        >
          <input
            type="checkbox"
            class="size-4 accent-n-brand"
            :checked="isSelected(target)"
            :disabled="selected.length >= MAX_TARGETS && !isSelected(target)"
            @change="toggle(target)"
          />
          <span
            aria-hidden="true"
            class="shrink-0 size-4 text-n-slate-11"
            :class="target.group ? 'i-lucide-users' : 'i-lucide-user-round'"
          />
          <span class="min-w-0 break-words">{{ label(target) }}</span>
        </label>
      </div>
      <p v-if="feedback" role="status">{{ feedback }}</p>
      <p
        class="pt-3 text-sm border-t border-n-weak text-n-slate-11 tabular-nums"
        aria-live="polite"
      >
        {{ summary }}
      </p>
    </fieldset>
  </Dialog>
</template>
