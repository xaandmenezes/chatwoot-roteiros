<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useStore } from 'dashboard/composables/store';
import { useLocale } from 'shared/composables/useLocale';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { REPLY_EDITOR_MODES } from 'dashboard/components/widgets/WootWriter/constants';
import MessageFormatter from 'shared/helpers/MessageFormatter.js';
import {
  TRAVEL_START_DATE_KEY,
  TRAVEL_END_DATE_KEY,
  parseTravelDate,
  formatTravelDate,
} from 'dashboard/helper/travelDates';
import psrCopilotAPI from 'dashboard/api/psrCopilot';
import psrTravelDatesAPI from 'dashboard/api/psrTravelDates';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  message: {
    type: Object,
    required: true,
  },
  conversationId: {
    type: [Number, String],
    required: true,
  },
  contactId: {
    type: [Number, String],
    default: null,
  },
});

const DONE_ACTIONS_STORAGE_KEY = 'psr_copilot_done_actions';
const MAX_DONE_ACTIONS = 200;

const readDoneActions = () => {
  try {
    const raw = window.sessionStorage.getItem(DONE_ACTIONS_STORAGE_KEY);
    const parsed = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed : [];
  } catch {
    return [];
  }
};

const hasDoneAction = actionKey => {
  if (!actionKey) return false;
  return readDoneActions().includes(actionKey);
};

const markDoneAction = actionKey => {
  if (!actionKey) return;
  try {
    const current = readDoneActions().filter(item => item !== actionKey);
    const next = [...current, actionKey].slice(-MAX_DONE_ACTIONS);
    window.sessionStorage.setItem(
      DONE_ACTIONS_STORAGE_KEY,
      JSON.stringify(next)
    );
  } catch {
    // Ignore storage quota or security errors in restricted contexts
  }
};

const { t } = useI18n();
const { resolvedLocale } = useLocale();
const store = useStore();

const noteActionKey = computed(() =>
  props.message?.id ? `note:${props.message.id}` : ''
);
const datesActionKey = computed(() =>
  props.message?.id ? `dates:${props.message.id}` : ''
);

const isSavingNote = ref(false);
const isNoteSaved = ref(hasDoneAction(noteActionKey.value));
const isApplyingDates = ref(false);
const isDatesApplied = ref(hasDoneAction(datesActionKey.value));

watch(
  () => props.message?.id,
  () => {
    isNoteSaved.value = hasDoneAction(noteActionKey.value);
    isDatesApplied.value = hasDoneAction(datesActionKey.value);
  }
);

const isUser = computed(() => props.message?.role === 'user');
const actions = computed(() => props.message?.actions || {});
const metadata = computed(() => props.message?.metadata || {});
const contextSources = computed(() => metadata.value?.context_sources || {});

const formattedHtml = computed(
  () => new MessageFormatter(props.message?.content || '').formattedMessage
);

const suggestedReply = computed(() => actions.value?.suggested_reply || '');
const privateNoteDraft = computed(
  () => actions.value?.private_note_draft || ''
);
const travelDates = computed(() => actions.value?.travel_dates || null);

const formatDateValue = value => {
  const parsed = parseTravelDate(value);
  return parsed ? formatTravelDate(parsed, resolvedLocale.value) : '';
};

const travelDateRows = computed(() => {
  if (!travelDates.value) return [];
  const existing = travelDates.value.existing || {};
  const rows = [
    {
      key: TRAVEL_START_DATE_KEY,
      label: t('PSR_COPILOT.ACTIONS.ARRIVAL_LABEL'),
      suggested: formatDateValue(travelDates.value[TRAVEL_START_DATE_KEY]),
      current: formatDateValue(existing[TRAVEL_START_DATE_KEY]),
    },
    {
      key: TRAVEL_END_DATE_KEY,
      label: t('PSR_COPILOT.ACTIONS.DEPARTURE_LABEL'),
      suggested: formatDateValue(travelDates.value[TRAVEL_END_DATE_KEY]),
      current: formatDateValue(existing[TRAVEL_END_DATE_KEY]),
    },
  ];
  return rows.filter(row => row.suggested);
});

const travelInterests = computed(() => {
  const raw = travelDates.value?.interests;
  return Array.isArray(raw) ? raw.filter(Boolean) : [];
});

const insertSuggestedReply = async () => {
  if (!suggestedReply.value) return;

  const currentMode = store?.getters?.['draftMessages/getReplyEditorMode'];
  const switchedFromPrivateNote =
    Boolean(currentMode) && currentMode !== REPLY_EDITOR_MODES.REPLY;

  if (switchedFromPrivateNote && store?.dispatch) {
    await store.dispatch('draftMessages/setReplyEditorMode', {
      mode: REPLY_EDITOR_MODES.REPLY,
    });
    await nextTick();
    await nextTick();
  }

  emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, suggestedReply.value);
  useAlert(
    switchedFromPrivateNote
      ? t('PSR_COPILOT.ACTIONS.INSERTED_SWITCHED_TO_REPLY_TOAST')
      : t('PSR_COPILOT.ACTIONS.INSERTED_TOAST')
  );
};

const savePrivateNote = async () => {
  if (!privateNoteDraft.value || isSavingNote.value || isNoteSaved.value) {
    return;
  }
  isSavingNote.value = true;
  try {
    await psrCopilotAPI.createPrivateNote(
      props.conversationId,
      privateNoteDraft.value
    );
    isNoteSaved.value = true;
    markDoneAction(noteActionKey.value);
    useAlert(t('PSR_COPILOT.ACTIONS.PRIVATE_NOTE_SAVED_TOAST'));
  } catch {
    useAlert(t('PSR_COPILOT.ACTIONS.PRIVATE_NOTE_ERROR'));
  } finally {
    isSavingNote.value = false;
  }
};

const applyTravelDates = async () => {
  if (!travelDates.value || isApplyingDates.value || isDatesApplied.value) {
    return;
  }
  isApplyingDates.value = true;
  const payload = {
    ...(travelDates.value[TRAVEL_START_DATE_KEY]
      ? { [TRAVEL_START_DATE_KEY]: travelDates.value[TRAVEL_START_DATE_KEY] }
      : {}),
    ...(travelDates.value[TRAVEL_END_DATE_KEY]
      ? { [TRAVEL_END_DATE_KEY]: travelDates.value[TRAVEL_END_DATE_KEY] }
      : {}),
    ...(travelDates.value.incoherent_with_existing
      ? { clear_conflicting: true }
      : {}),
    evidence: travelDates.value.evidence,
    interests: travelInterests.value,
  };

  try {
    const { data } = await psrTravelDatesAPI.apply(
      props.conversationId,
      payload
    );
    if (props.contactId && data?.custom_attributes && store?.dispatch) {
      store.dispatch('contacts/setContact', {
        id: props.contactId,
        custom_attributes: data.custom_attributes,
      });
    }
    isDatesApplied.value = true;
    markDoneAction(datesActionKey.value);
    useAlert(t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_APPLIED_TOAST'));
  } catch {
    useAlert(t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_ERROR'));
  } finally {
    isApplyingDates.value = false;
  }
};
</script>

<template>
  <article
    class="flex flex-col gap-2 rounded-xl border p-3 text-xs"
    :class="
      isUser
        ? 'border-n-brand/30 bg-n-brand/10 text-n-slate-12 ms-6'
        : 'border-n-weak bg-n-solid-2 text-n-slate-12 me-2'
    "
    :data-testid="isUser ? 'psr-copilot-user-msg' : 'psr-copilot-assistant-msg'"
  >
    <header class="flex items-center justify-between gap-2 text-[11px]">
      <span class="font-semibold text-n-slate-11">
        {{
          isUser
            ? t('PSR_COPILOT.ROLES.AGENT')
            : t('PSR_COPILOT.ROLES.ASSISTANT')
        }}
      </span>
      <span
        v-if="!isUser && metadata.model"
        class="truncate text-[10px] text-n-slate-10"
      >
        {{ metadata.provider_name ? `${metadata.provider_name} · ` : ''
        }}{{ metadata.model }}
      </span>
    </header>

    <p v-if="isUser" class="m-0 whitespace-pre-wrap break-words leading-5">
      {{ message.content }}
    </p>
    <div
      v-else
      v-dompurify-html="formattedHtml"
      class="prose prose-sm prose-bubble !max-w-none break-words text-n-slate-12"
    />

    <div
      v-if="
        !isUser &&
        (contextSources.audio_transcripts > 0 || contextSources.viari_linked)
      "
      class="flex flex-wrap gap-1.5"
    >
      <span
        v-if="contextSources.audio_transcripts > 0"
        class="inline-flex items-center gap-1 rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-11"
      >
        <span class="i-lucide-mic size-3" aria-hidden="true" />
        {{
          t('PSR_COPILOT.CONTEXT_BADGES.AUDIO_COUNT', {
            count: contextSources.audio_transcripts,
          })
        }}
      </span>
      <span
        v-if="contextSources.viari_linked"
        class="inline-flex items-center gap-1 rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-11"
      >
        <span class="i-lucide-briefcase size-3" aria-hidden="true" />
        {{ t('PSR_COPILOT.CONTEXT_BADGES.VIARI_USED') }}
      </span>
    </div>

    <div
      v-if="!isUser && suggestedReply"
      data-testid="psr-copilot-suggested-reply-card"
      class="flex flex-col gap-2 rounded-lg border border-n-weak bg-n-surface-2 p-2.5"
    >
      <span class="text-[11px] font-medium text-n-slate-11">
        {{ t('PSR_COPILOT.ACTIONS.SUGGESTED_REPLY_TITLE') }}
      </span>
      <p class="m-0 whitespace-pre-wrap break-words text-xs text-n-slate-12">
        {{ suggestedReply }}
      </p>
      <div class="flex items-center gap-2">
        <Button
          faded
          xs
          blue
          icon="i-lucide-corner-down-left"
          data-testid="psr-copilot-insert-reply-btn"
          :label="t('PSR_COPILOT.ACTIONS.INSERT_IN_COMPOSER')"
          @click="insertSuggestedReply"
        />
      </div>
    </div>

    <div
      v-if="!isUser && travelDateRows.length"
      data-testid="psr-copilot-travel-dates-card"
      class="flex flex-col gap-2 rounded-lg border border-n-weak bg-n-surface-2 p-2.5"
    >
      <span class="text-[11px] font-medium text-n-slate-11">
        {{
          travelDates.conflict
            ? t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_CONFLICT_TITLE')
            : t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_TITLE')
        }}
      </span>

      <dl class="m-0 flex flex-col gap-1">
        <div
          v-for="row in travelDateRows"
          :key="row.key"
          class="flex flex-wrap items-baseline justify-between gap-2"
        >
          <dt class="text-n-slate-11">{{ row.label }}</dt>
          <dd class="m-0 flex items-center gap-1.5 font-medium text-n-slate-12">
            <span
              v-if="
                travelDates.conflict &&
                row.current &&
                row.current !== row.suggested
              "
              class="line-through text-n-slate-10 font-normal"
            >
              {{ row.current }}
            </span>
            <span
              v-if="
                travelDates.conflict &&
                row.current &&
                row.current !== row.suggested
              "
              class="i-lucide-arrow-right size-3 text-n-slate-10"
              aria-hidden="true"
            />
            <span>{{ row.suggested }}</span>
          </dd>
        </div>
      </dl>

      <p
        v-if="travelDates.incoherent_with_existing"
        data-testid="psr-copilot-travel-dates-incoherent-hint"
        class="m-0 rounded-md border border-n-amber-6/60 bg-n-amber-2/50 px-2 py-1 text-[11px] text-n-amber-11"
      >
        {{ t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_INCOHERENT_HINT') }}
      </p>

      <p
        v-if="travelDates.evidence"
        class="m-0 text-[11px] text-n-slate-11 break-words"
      >
        {{ travelDates.evidence }}
      </p>

      <div v-if="travelInterests.length" class="flex flex-wrap gap-1">
        <span
          v-for="tag in travelInterests"
          :key="tag"
          class="inline-flex items-center rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-12"
        >
          {{ tag }}
        </span>
      </div>

      <div class="flex items-center gap-2">
        <Button
          solid
          xs
          blue
          icon="i-lucide-calendar-check"
          data-testid="psr-copilot-apply-dates-btn"
          :is-loading="isApplyingDates"
          :disabled="isApplyingDates || isDatesApplied"
          :label="
            isDatesApplied
              ? t('PSR_COPILOT.ACTIONS.TRAVEL_DATES_APPLIED')
              : isApplyingDates
                ? t('PSR_COPILOT.ACTIONS.APPLYING_TRAVEL_DATES')
                : t('PSR_COPILOT.ACTIONS.APPLY_TRAVEL_DATES')
          "
          @click="applyTravelDates"
        />
      </div>
    </div>

    <div
      v-if="!isUser && privateNoteDraft"
      data-testid="psr-copilot-private-note-card"
      class="flex flex-col gap-2 rounded-lg border border-n-amber-6/60 bg-n-amber-2/40 p-2.5"
    >
      <span class="text-[11px] font-medium text-n-slate-11">
        {{ t('PSR_COPILOT.ACTIONS.PRIVATE_NOTE_TITLE') }}
      </span>
      <p class="m-0 whitespace-pre-wrap break-words text-xs text-n-slate-12">
        {{ privateNoteDraft }}
      </p>
      <div class="flex items-center gap-2">
        <Button
          faded
          xs
          amber
          icon="i-lucide-sticky-note"
          data-testid="psr-copilot-save-note-btn"
          :is-loading="isSavingNote"
          :disabled="isSavingNote || isNoteSaved"
          :label="
            isNoteSaved
              ? t('PSR_COPILOT.ACTIONS.PRIVATE_NOTE_SAVED')
              : isSavingNote
                ? t('PSR_COPILOT.ACTIONS.SAVING_PRIVATE_NOTE')
                : t('PSR_COPILOT.ACTIONS.SAVE_PRIVATE_NOTE')
          "
          @click="savePrivateNote"
        />
      </div>
    </div>
  </article>
</template>
