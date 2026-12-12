<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import {
  isAbortError,
  useAbortableRequest,
} from 'dashboard/composables/useAbortableRequest';
import { useStore } from 'dashboard/composables/store';
import { useLocale } from 'shared/composables/useLocale';
import {
  TRAVEL_START_DATE_KEY,
  TRAVEL_END_DATE_KEY,
  parseTravelDate,
  formatTravelDate,
} from 'dashboard/helper/travelDates';
import psrTravelDatesAPI from 'dashboard/api/psrTravelDates';
import NextButton from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  contact: {
    type: Object,
    default: () => ({}),
  },
});

const NOTICE_STYLES = Object.freeze({
  applied: 'border-n-teal-6 bg-n-teal-2 text-n-teal-11',
  not_found: 'border-n-weak bg-n-alpha-1 text-n-slate-11',
  not_configured: 'border-n-amber-6 bg-n-amber-2 text-n-amber-11',
  error: 'border-n-ruby-6 bg-n-ruby-2 text-n-ruby-11',
});

const { t } = useI18n();
const { resolvedLocale } = useLocale();
const store = useStore();

const isExtracting = ref(false);
const isApplying = ref(false);
const result = ref(null);
const noticeType = ref('');
const noticeMessage = ref('');
let activeRequestToken = 0;
const { run: runAbortableRequest, abort: abortActiveRequest } =
  useAbortableRequest();

const resetState = () => {
  activeRequestToken += 1;
  abortActiveRequest();
  isExtracting.value = false;
  isApplying.value = false;
  result.value = null;
  noticeType.value = '';
  noticeMessage.value = '';
};

onBeforeUnmount(() => {
  abortActiveRequest();
});

watch(
  () => [props.conversationId, props.contact?.id],
  () => {
    resetState();
  }
);

const formatDateValue = value => {
  const parsed = parseTravelDate(value);
  return parsed ? formatTravelDate(parsed, resolvedLocale.value) : '';
};

const interests = computed(() => {
  const raw = result.value?.interests;
  return Array.isArray(raw) ? raw.filter(Boolean) : [];
});

const isSuggestion = computed(() => result.value?.status === 'suggestion');
const hasConflict = computed(() => Boolean(result.value?.conflict));
const isIncoherentConflict = computed(() =>
  Boolean(result.value?.incoherent_with_existing)
);

const confidenceLabels = computed(() => ({
  high: t('PSR_TRAVEL_DATES.CONFIDENCE.high'),
  medium: t('PSR_TRAVEL_DATES.CONFIDENCE.medium'),
  low: t('PSR_TRAVEL_DATES.CONFIDENCE.low'),
}));

const confidenceLabel = computed(() => {
  const level = result.value?.confidence;
  return confidenceLabels.value[level] || '';
});

const suggestedRows = computed(() => {
  if (!isSuggestion.value) return [];
  const extracted = result.value?.extracted || {};
  const existing = result.value?.existing || {};
  const fields = [
    {
      key: TRAVEL_START_DATE_KEY,
      label: t('PSR_TRAVEL_DATES.ARRIVAL_LABEL'),
      suggested: formatDateValue(extracted[TRAVEL_START_DATE_KEY]),
      current: formatDateValue(existing[TRAVEL_START_DATE_KEY]),
    },
    {
      key: TRAVEL_END_DATE_KEY,
      label: t('PSR_TRAVEL_DATES.DEPARTURE_LABEL'),
      suggested: formatDateValue(extracted[TRAVEL_END_DATE_KEY]),
      current: formatDateValue(existing[TRAVEL_END_DATE_KEY]),
    },
  ];
  return fields.filter(field => field.suggested);
});

const noticeClass = computed(
  () => NOTICE_STYLES[noticeType.value] || NOTICE_STYLES.not_found
);

const syncContactCustomAttributes = customAttributes => {
  if (!props.contact?.id || !customAttributes || !store?.dispatch) return;
  store.dispatch('contacts/setContact', {
    id: props.contact.id,
    custom_attributes: customAttributes,
  });
};

const handleExtract = async () => {
  if (isExtracting.value || isApplying.value) return;

  const token = activeRequestToken + 1;
  activeRequestToken = token;
  isExtracting.value = true;
  noticeType.value = '';
  noticeMessage.value = '';
  result.value = null;

  try {
    const response = await runAbortableRequest(signal =>
      psrTravelDatesAPI.extract(props.conversationId, { signal })
    );
    if (!response || token !== activeRequestToken) return;

    const data = response.data || {};
    result.value = data;

    if (data.status === 'applied') {
      syncContactCustomAttributes(data.custom_attributes);
      noticeType.value = 'applied';
      noticeMessage.value = data.unchanged
        ? t('PSR_TRAVEL_DATES.APPLIED_UNCHANGED')
        : t('PSR_TRAVEL_DATES.APPLIED_NOTICE');
      if (!data.unchanged) {
        useAlert(t('PSR_TRAVEL_DATES.APPLIED_TOAST'));
      }
    } else if (data.status === 'not_found') {
      noticeType.value = 'not_found';
      noticeMessage.value = t('PSR_TRAVEL_DATES.NOT_FOUND');
    }
  } catch (error) {
    if (isAbortError(error) || token !== activeRequestToken) return;
    const errorCode = error?.response?.data?.error;
    if (error?.response?.status === 422 && errorCode === 'not_configured') {
      noticeType.value = 'not_configured';
      noticeMessage.value = t('PSR_TRAVEL_DATES.NOT_CONFIGURED');
    } else {
      noticeType.value = 'error';
      noticeMessage.value = t('PSR_TRAVEL_DATES.ERROR');
    }
  } finally {
    if (token === activeRequestToken) {
      isExtracting.value = false;
    }
  }
};

const handleApply = async () => {
  if (!isSuggestion.value || isApplying.value) return;

  const token = activeRequestToken + 1;
  activeRequestToken = token;
  isApplying.value = true;
  noticeType.value = '';
  noticeMessage.value = '';

  const extracted = result.value?.extracted || {};
  const payload = {
    ...(extracted[TRAVEL_START_DATE_KEY]
      ? { [TRAVEL_START_DATE_KEY]: extracted[TRAVEL_START_DATE_KEY] }
      : {}),
    ...(extracted[TRAVEL_END_DATE_KEY]
      ? { [TRAVEL_END_DATE_KEY]: extracted[TRAVEL_END_DATE_KEY] }
      : {}),
    ...(isIncoherentConflict.value ? { clear_conflicting: true } : {}),
    evidence: result.value?.evidence,
    interests: interests.value,
  };

  try {
    const response = await runAbortableRequest(signal =>
      psrTravelDatesAPI.apply(props.conversationId, payload, { signal })
    );
    if (!response || token !== activeRequestToken) return;

    const data = response.data || {};
    syncContactCustomAttributes(data.custom_attributes);
    result.value = {
      ...result.value,
      status: 'applied',
    };
    noticeType.value = 'applied';
    noticeMessage.value = t('PSR_TRAVEL_DATES.APPLIED_NOTICE');
    useAlert(t('PSR_TRAVEL_DATES.APPLIED_TOAST'));
  } catch (error) {
    if (isAbortError(error) || token !== activeRequestToken) return;
    noticeType.value = 'error';
    noticeMessage.value = t('PSR_TRAVEL_DATES.APPLY_ERROR');
  } finally {
    if (token === activeRequestToken) {
      isApplying.value = false;
    }
  }
};

const handleDismiss = () => {
  result.value = null;
  noticeType.value = '';
  noticeMessage.value = '';
};
</script>

<template>
  <div class="contents">
    <NextButton
      faded
      xs
      slate
      icon="i-lucide-sparkles"
      data-testid="extract-travel-dates-btn"
      :is-loading="isExtracting"
      :disabled="isExtracting || isApplying"
      :label="
        isExtracting
          ? t('PSR_TRAVEL_DATES.EXTRACTING')
          : t('PSR_TRAVEL_DATES.EXTRACT_BUTTON')
      "
      @click="handleExtract"
    />

    <div
      v-if="isSuggestion"
      data-testid="travel-dates-suggestion-card"
      class="flex flex-col gap-2 w-full rounded-lg border border-n-weak bg-n-solid-2 p-2.5 text-xs text-n-slate-12"
    >
      <div class="flex items-start justify-between gap-2">
        <span class="font-medium text-n-slate-12">
          {{
            hasConflict
              ? t('PSR_TRAVEL_DATES.CONFLICT_TITLE')
              : t('PSR_TRAVEL_DATES.SUGGESTION_TITLE')
          }}
        </span>
        <span
          v-if="confidenceLabel"
          class="shrink-0 rounded bg-n-alpha-2 px-1.5 py-0.5 text-[11px] text-n-slate-11"
        >
          {{ confidenceLabel }}
        </span>
      </div>

      <p
        v-if="hasConflict || isIncoherentConflict"
        class="m-0 text-[11px] text-n-amber-11"
      >
        {{
          isIncoherentConflict
            ? t('PSR_TRAVEL_DATES.INCOHERENT_CONFLICT_HINT')
            : t('PSR_TRAVEL_DATES.CONFLICT_HINT')
        }}
      </p>

      <dl class="m-0 flex flex-col gap-1">
        <div
          v-for="row in suggestedRows"
          :key="row.key"
          class="flex flex-wrap items-baseline justify-between gap-x-2 gap-y-0.5"
        >
          <dt class="text-n-slate-11">{{ row.label }}</dt>
          <dd class="m-0 flex items-center gap-1.5 font-medium text-n-slate-12">
            <span
              v-if="hasConflict && row.current && row.current !== row.suggested"
              class="line-through text-n-slate-10 font-normal"
              :title="t('PSR_TRAVEL_DATES.CURRENT_LABEL')"
            >
              {{ row.current }}
            </span>
            <span
              v-if="hasConflict && row.current && row.current !== row.suggested"
              class="i-lucide-arrow-right size-3 text-n-slate-10"
              aria-hidden="true"
            />
            <span :title="t('PSR_TRAVEL_DATES.SUGGESTED_LABEL')">
              {{ row.suggested }}
            </span>
          </dd>
        </div>
      </dl>

      <p
        v-if="result?.evidence"
        data-testid="travel-dates-evidence"
        class="m-0 text-[11px] text-n-slate-11 break-words"
      >
        {{ result.evidence }}
      </p>

      <div
        v-if="interests.length"
        data-testid="travel-dates-interests"
        class="flex flex-col gap-1"
      >
        <span class="text-[11px] font-medium text-n-slate-11">
          {{ t('PSR_TRAVEL_DATES.INTERESTS_LABEL') }}
        </span>
        <div class="flex flex-wrap gap-1">
          <span
            v-for="tag in interests"
            :key="tag"
            class="inline-flex items-center rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[11px] text-n-slate-12"
          >
            {{ tag }}
          </span>
        </div>
      </div>

      <div class="flex items-center gap-2 pt-0.5">
        <NextButton
          solid
          xs
          blue
          data-testid="apply-travel-dates-btn"
          :is-loading="isApplying"
          :disabled="isApplying"
          :label="
            isApplying
              ? t('PSR_TRAVEL_DATES.APPLYING')
              : t('PSR_TRAVEL_DATES.APPLY_BUTTON')
          "
          @click="handleApply"
        />
        <NextButton
          ghost
          xs
          slate
          data-testid="dismiss-travel-dates-btn"
          :disabled="isApplying"
          :label="t('PSR_TRAVEL_DATES.DISMISS_BUTTON')"
          @click="handleDismiss"
        />
      </div>
    </div>

    <div
      v-if="noticeMessage"
      data-testid="travel-dates-status-notice"
      role="status"
      class="flex flex-col gap-1.5 w-full rounded-lg border px-2.5 py-2 text-xs"
      :class="noticeClass"
    >
      <div class="flex items-start justify-between gap-2">
        <p class="m-0 break-words">{{ noticeMessage }}</p>
        <NextButton
          ghost
          xs
          slate
          icon="i-lucide-x"
          :aria-label="t('PSR_TRAVEL_DATES.CLOSE_NOTICE')"
          class="shrink-0 -me-1 -mt-0.5"
          @click="handleDismiss"
        />
      </div>

      <div
        v-if="!isSuggestion && interests.length"
        data-testid="travel-dates-interests"
        class="flex flex-col gap-1 pt-0.5"
      >
        <span class="text-[11px] font-medium text-n-slate-11">
          {{ t('PSR_TRAVEL_DATES.INTERESTS_LABEL') }}
        </span>
        <div class="flex flex-wrap gap-1">
          <span
            v-for="tag in interests"
            :key="tag"
            class="inline-flex items-center rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[11px] text-n-slate-12"
          >
            {{ tag }}
          </span>
        </div>
      </div>
    </div>
  </div>
</template>
