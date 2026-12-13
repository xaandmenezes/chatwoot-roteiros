<script setup>
import { computed, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMapGetter, useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import { useUISettings } from 'dashboard/composables/useUISettings';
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

const MS_PER_MINUTE = 60 * 1000;
const MINUTES_PER_HOUR = 60;
const HOURS_PER_DAY = 24;
const MAX_RELATIVE_DAYS = 7;

const { t, locale } = useI18n();
const store = useStore();
const { currentAccount } = useAccount();
const { uiSettings, updateUISettings } = useUISettings();

const currentChat = useMapGetter('getSelectedChat');
const getRecap = useMapGetter('psrRecap/getRecap');
const isFetchingGetter = useMapGetter('psrRecap/isFetching');
const isRefreshingGetter = useMapGetter('psrRecap/isRefreshing');

const isRecapConfigured = computed(() =>
  Boolean(currentAccount.value?.psr_ai_recap_enabled)
);

const isWhatsAppGroup = computed(() =>
  String(
    props.contact?.identifier ||
      currentChat.value?.meta?.sender?.identifier ||
      ''
  ).endsWith('@g.us')
);

const isVisible = computed(
  () =>
    Boolean(props.conversationId) &&
    isRecapConfigured.value &&
    !isWhatsAppGroup.value
);

const isOpen = computed(() => uiSettings.value?.is_psr_recap_open !== false);

const recap = computed(() => getRecap.value?.(props.conversationId) || null);
const isFetching = computed(() =>
  Boolean(isFetchingGetter.value?.(props.conversationId))
);
const isRefreshing = computed(() =>
  Boolean(isRefreshingGetter.value?.(props.conversationId))
);

const summaryText = computed(() =>
  String(recap.value?.summary_text || '').trim()
);
const hasSummary = computed(() => Boolean(summaryText.value));
const status = computed(() => recap.value?.status || 'idle');
const isUpdating = computed(
  () => status.value === 'updating' || isRefreshing.value
);

const resolvedLocale = computed(() => {
  const rawLocale = locale?.value;
  if (!rawLocale) return 'pt-BR';
  const normalized = rawLocale.replace(/_/g, '-');
  return Intl.DateTimeFormat.supportedLocalesOf([normalized]).length
    ? normalized
    : 'en';
});

const formattedAbsoluteTime = computed(() => {
  const generatedAt = recap.value?.generated_at;
  if (!generatedAt) return '';
  const parsed = new Date(generatedAt);
  if (Number.isNaN(parsed.getTime())) return '';
  return new Intl.DateTimeFormat(resolvedLocale.value, {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  }).format(parsed);
});

const formattedFreshness = computed(() => {
  const generatedAt = recap.value?.generated_at;
  if (!generatedAt) return '';
  const parsed = new Date(generatedAt);
  if (Number.isNaN(parsed.getTime())) return '';

  const diffMinutes = Math.floor(
    (Date.now() - parsed.getTime()) / MS_PER_MINUTE
  );
  if (diffMinutes < 1) {
    return t('PSR_RECAP.TIME.JUST_NOW');
  }
  if (diffMinutes < MINUTES_PER_HOUR) {
    return t('PSR_RECAP.TIME.MINUTES_AGO', { count: diffMinutes });
  }
  const diffHours = Math.floor(diffMinutes / MINUTES_PER_HOUR);
  if (diffHours < HOURS_PER_DAY) {
    return t('PSR_RECAP.TIME.HOURS_AGO', { count: diffHours });
  }
  const diffDays = Math.floor(diffHours / HOURS_PER_DAY);
  if (diffDays <= MAX_RELATIVE_DAYS) {
    return t('PSR_RECAP.TIME.DAYS_AGO', { count: diffDays });
  }
  return formattedAbsoluteTime.value;
});

const toggleOpen = () => {
  updateUISettings({ is_psr_recap_open: !isOpen.value });
};

const fetchRecap = async targetConversationId => {
  try {
    await store.dispatch('psrRecap/fetch', targetConversationId);
  } catch {
    // Error state is handled by the store module
  }
};

const handleRefresh = async () => {
  if (!props.conversationId || isUpdating.value) return;
  try {
    await store.dispatch('psrRecap/refresh', props.conversationId);
  } catch {
    // Error state is handled by the store module
  }
};

watch(
  [() => props.conversationId, isVisible],
  ([conversationId, visible]) => {
    if (visible && conversationId) {
      fetchRecap(conversationId);
    }
  },
  { immediate: true }
);
</script>

<!-- eslint-disable-next-line vue/no-root-v-if -- Omit card DOM completely when recap is unconfigured or conversation is a WhatsApp group -->
<template>
  <section
    v-if="isVisible"
    data-testid="psr-conversation-recap-card"
    class="mx-2 mb-3 rounded-xl border border-n-weak bg-n-solid-2/70 px-3.5 py-2.5"
  >
    <div class="flex items-center justify-between gap-2">
      <button
        type="button"
        data-testid="psr-recap-toggle-header"
        :aria-expanded="String(isOpen)"
        class="flex min-w-0 flex-1 items-center gap-2 text-start"
        @click="toggleOpen"
      >
        <span class="text-xs font-semibold text-n-slate-11">
          {{ t('PSR_RECAP.TITLE') }}
        </span>
        <span
          v-if="isUpdating"
          data-testid="psr-recap-updating-badge"
          class="inline-flex items-center gap-1 truncate text-[11px] text-n-slate-10"
        >
          <span
            class="i-lucide-loader-circle size-3 shrink-0 animate-spin"
            aria-hidden="true"
          />
          <span class="truncate">{{ t('PSR_RECAP.UPDATING') }}</span>
        </span>
        <span
          v-else-if="formattedFreshness"
          data-testid="psr-recap-freshness"
          :title="formattedAbsoluteTime"
          class="truncate text-[11px] text-n-slate-10"
        >
          {{ formattedFreshness }}
        </span>
      </button>

      <div class="flex shrink-0 items-center gap-0.5">
        <button
          type="button"
          data-testid="psr-recap-refresh-button"
          :aria-label="t('PSR_RECAP.REFRESH_ARIA_LABEL')"
          :title="t('PSR_RECAP.REFRESH_ARIA_LABEL')"
          :disabled="isUpdating"
          class="inline-flex size-6 items-center justify-center rounded-md text-n-slate-10 transition-colors hover:bg-n-alpha-2 hover:text-n-slate-12 disabled:cursor-not-allowed disabled:opacity-50"
          @click="handleRefresh"
        >
          <span
            class="i-lucide-refresh-cw size-3.5"
            :class="{ 'animate-spin': isUpdating }"
            aria-hidden="true"
          />
        </button>

        <button
          type="button"
          data-testid="psr-recap-chevron-button"
          :aria-label="
            isOpen
              ? t('PSR_RECAP.COLLAPSE_ARIA_LABEL')
              : t('PSR_RECAP.EXPAND_ARIA_LABEL')
          "
          :aria-expanded="String(isOpen)"
          class="inline-flex size-6 items-center justify-center rounded-md text-n-slate-10 transition-colors hover:bg-n-alpha-2 hover:text-n-slate-12"
          @click="toggleOpen"
        >
          <span
            class="i-lucide-chevron-down size-3.5 transition-transform duration-150"
            :class="{ 'rotate-180': !isOpen }"
            aria-hidden="true"
          />
        </button>
      </div>
    </div>

    <div
      v-if="isOpen"
      data-testid="psr-recap-body"
      class="mt-2 border-t border-n-weak/70 pt-2"
    >
      <p
        v-if="hasSummary"
        data-testid="psr-recap-summary"
        class="m-0 whitespace-pre-line text-xs leading-5 text-n-slate-12"
      >
        {{ summaryText }}
      </p>

      <p
        v-else-if="isUpdating"
        data-testid="psr-recap-generating"
        class="m-0 text-xs leading-5 text-n-slate-10"
        role="status"
      >
        {{ t('PSR_RECAP.GENERATING') }}
      </p>

      <div
        v-else-if="isFetching && !recap"
        data-testid="psr-recap-loading"
        class="flex flex-col gap-1.5 py-0.5"
        role="status"
      >
        <div class="h-3 w-full animate-pulse rounded bg-n-alpha-2" />
        <div class="h-3 w-4/5 animate-pulse rounded bg-n-alpha-2" />
      </div>

      <div
        v-else-if="status === 'failed'"
        data-testid="psr-recap-error"
        class="flex flex-wrap items-center justify-between gap-2"
        role="alert"
      >
        <p class="m-0 text-xs text-n-ruby-11">
          {{ t('PSR_RECAP.ERROR') }}
        </p>
        <NextButton
          type="button"
          ghost
          xs
          color="ruby"
          data-testid="psr-recap-retry-button"
          :label="t('PSR_RECAP.RETRY_BUTTON')"
          @click="handleRefresh"
        />
      </div>

      <div
        v-else
        data-testid="psr-recap-empty"
        class="flex flex-wrap items-center justify-between gap-2"
      >
        <p class="m-0 text-xs text-n-slate-11">
          {{ t('PSR_RECAP.EMPTY_HINT') }}
        </p>
        <NextButton
          type="button"
          ghost
          xs
          slate
          data-testid="psr-recap-generate-button"
          :label="t('PSR_RECAP.GENERATE_BUTTON')"
          @click="handleRefresh"
        />
      </div>
    </div>
  </section>
</template>
