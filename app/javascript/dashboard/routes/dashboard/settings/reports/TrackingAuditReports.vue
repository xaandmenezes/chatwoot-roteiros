<script setup>
import { computed, onMounted, ref, shallowRef, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRoute, useRouter } from 'vue-router';
import { subDays } from 'date-fns';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import ReportsAPI from 'dashboard/api/reports';
import { DATE_RANGE_TYPES } from 'dashboard/components/ui/DatePicker/helpers/DatePickerHelper';
import { getUnixStartOfDay, getUnixEndOfDay } from 'helpers/DateHelper';
import { frontendURL, conversationUrl } from 'dashboard/helper/URLHelper';
import WootDatePicker from 'dashboard/components/ui/DatePicker/DatePicker.vue';
import V4Button from 'dashboard/components-next/button/Button.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import ReportHeader from './components/ReportHeader.vue';

const LAYER_COLORS = {
  ref_code: 'teal',
  ad_payload: 'blue',
  attribution_rule: 'iris',
  temporal_window: 'amber',
  tag_map: 'slate',
  unknown: 'ruby',
};

const LAYER_BAR_CLASSES = {
  ref_code: 'fill-n-teal-9',
  ad_payload: 'fill-n-blue-9',
  attribution_rule: 'fill-n-iris-9',
  temporal_window: 'fill-n-amber-9',
  tag_map: 'fill-n-slate-9',
  unknown: 'fill-n-ruby-9',
};

const createEmptyAuditData = () => ({
  summary: {
    total_conversations: 0,
    tracked_conversations: 0,
    unknown_conversations: 0,
    tracking_coverage_rate: 0,
    ref_code_count: 0,
    temporal_window_count: 0,
    click_matched_count: 0,
    click_candidates_count: 0,
    click_match_rate: 0,
    ref_code_preservation_rate: 0,
    compared_count: 0,
    aligned_count: 0,
    divergent_count: 0,
    alignment_rate: 0,
    unresolved_lid_count: 0,
  },
  quality: {
    automatic_origin_count: 0,
    declared_only_count: 0,
    verified_ref_code_count: 0,
    unverified_ref_code_count: 0,
    unchecked_ref_code_count: 0,
    ref_code_verification_rate: 0,
    generic_tracked_link_count: 0,
    with_campaign_count: 0,
    campaign_coverage_rate: 0,
    with_creative_count: 0,
    creative_coverage_rate: 0,
    conflicting_signals_count: 0,
  },
  layers: [],
  alignment_matrix: {
    configured: true,
    excluded_system_labels: [],
    tracked_origins: [],
    manual_origins: [],
    cells: [],
    totals: {
      compared: 0,
      aligned: 0,
      divergent: 0,
      alignment_rate: 0,
    },
  },
  samples: {
    divergent: [],
    unknown: [],
    unresolved_lid: [],
    conflicts: [],
    unverified_ref: [],
  },
});

const { t } = useI18n();
const route = useRoute();
const router = useRouter();
const store = useStore();
const { run, isPending } = useAbortableRequest();

const inboxes = useMapGetter('inboxes/getInboxes');

const dateRange = ref([subDays(new Date(), 6), new Date()]);
const selectedRangeType = shallowRef(DATE_RANGE_TYPES.LAST_7_DAYS);
const selectedInboxId = shallowRef('');
const activeSampleTab = shallowRef('divergent');
const hasError = shallowRef(false);
const auditData = ref(createEmptyAuditData());

const from = computed(() => getUnixStartOfDay(dateRange.value[0]));
const to = computed(() => getUnixEndOfDay(dateRange.value[1]));

const normalizedInboxIds = computed(() =>
  selectedInboxId.value ? [Number(selectedInboxId.value)] : undefined
);

const inboxOptions = computed(() => [
  { value: '', label: t('TRACKING_AUDIT.FILTERS.ALL_INBOXES') },
  ...(inboxes.value || []).map(inbox => ({
    value: String(inbox.id),
    label: inbox.name,
  })),
]);

const hasActiveFilters = computed(() => Boolean(selectedInboxId.value));

const summary = computed(() => auditData.value.summary || {});
const quality = computed(() => auditData.value.quality || {});
const layers = computed(() => auditData.value.layers || []);
const matrix = computed(() => auditData.value.alignment_matrix || {});
const samples = computed(() => auditData.value.samples || {});

const formatCount = value => Number(value || 0).toLocaleString();
const formatRate = value => `${Number(Number(value || 0).toFixed(1))}%`;
const clampPercent = value => Math.min(Math.max(Number(value) || 0, 0), 100);

const kpiCards = computed(() => [
  {
    key: 'coverage',
    label: t('TRACKING_AUDIT.KPIS.COVERAGE.LABEL'),
    value: formatRate(summary.value.tracking_coverage_rate),
    subtitle: t('TRACKING_AUDIT.KPIS.COVERAGE.SUBTITLE', {
      tracked: formatCount(summary.value.tracked_conversations),
      total: formatCount(summary.value.total_conversations),
    }),
  },
  {
    key: 'ref_preservation',
    label: t('TRACKING_AUDIT.KPIS.REF_PRESERVATION.LABEL'),
    value: formatRate(summary.value.ref_code_preservation_rate),
    subtitle: t('TRACKING_AUDIT.KPIS.REF_PRESERVATION.SUBTITLE', {
      refCount: formatCount(summary.value.ref_code_count),
      candidates: formatCount(summary.value.click_candidates_count),
    }),
  },
  {
    key: 'click_match',
    label: t('TRACKING_AUDIT.KPIS.CLICK_MATCH.LABEL'),
    value: formatRate(summary.value.click_match_rate),
    subtitle: t('TRACKING_AUDIT.KPIS.CLICK_MATCH.SUBTITLE', {
      matched: formatCount(summary.value.click_matched_count),
    }),
  },
  {
    key: 'alignment',
    label: t('TRACKING_AUDIT.KPIS.ALIGNMENT.LABEL'),
    value: formatRate(summary.value.alignment_rate),
    subtitle: t('TRACKING_AUDIT.KPIS.ALIGNMENT.SUBTITLE', {
      aligned: formatCount(summary.value.aligned_count),
      divergent: formatCount(summary.value.divergent_count),
      lids: formatCount(summary.value.unresolved_lid_count),
    }),
  },
]);

const qualityCards = computed(() => [
  {
    key: 'origin_split',
    label: t('TRACKING_AUDIT.QUALITY.ORIGIN_SPLIT.LABEL'),
    value: formatCount(quality.value.automatic_origin_count),
    subtitle: t('TRACKING_AUDIT.QUALITY.ORIGIN_SPLIT.SUBTITLE', {
      declared: formatCount(quality.value.declared_only_count),
    }),
  },
  {
    key: 'ref_verification',
    label: t('TRACKING_AUDIT.QUALITY.REF_VERIFICATION.LABEL'),
    value: formatRate(quality.value.ref_code_verification_rate),
    subtitle: t('TRACKING_AUDIT.QUALITY.REF_VERIFICATION.SUBTITLE', {
      verified: formatCount(quality.value.verified_ref_code_count),
      unverified: formatCount(quality.value.unverified_ref_code_count),
      generic: formatCount(quality.value.generic_tracked_link_count),
    }),
  },
  {
    key: 'campaign_creative',
    label: t('TRACKING_AUDIT.QUALITY.CAMPAIGN_CREATIVE.LABEL'),
    value: formatRate(quality.value.campaign_coverage_rate),
    subtitle: t('TRACKING_AUDIT.QUALITY.CAMPAIGN_CREATIVE.SUBTITLE', {
      campaigns: formatCount(quality.value.with_campaign_count),
      creatives: formatCount(quality.value.with_creative_count),
    }),
  },
  {
    key: 'conflicts',
    label: t('TRACKING_AUDIT.QUALITY.CONFLICTS.LABEL'),
    value: formatCount(quality.value.conflicting_signals_count),
    subtitle: t('TRACKING_AUDIT.QUALITY.CONFLICTS.SUBTITLE', {
      unchecked: formatCount(quality.value.unchecked_ref_code_count),
    }),
  },
]);

const layerLabel = key => {
  const labels = {
    ref_code: t('TRACKING_AUDIT.LAYERS.NAMES.REF_CODE'),
    ad_payload: t('TRACKING_AUDIT.LAYERS.NAMES.AD_PAYLOAD'),
    attribution_rule: t('TRACKING_AUDIT.LAYERS.NAMES.ATTRIBUTION_RULE'),
    temporal_window: t('TRACKING_AUDIT.LAYERS.NAMES.TEMPORAL_WINDOW'),
    tag_map: t('TRACKING_AUDIT.LAYERS.NAMES.TAG_MAP'),
    unknown: t('TRACKING_AUDIT.LAYERS.NAMES.UNKNOWN'),
  };
  return labels[key] || labels.unknown;
};

const layerColor = key => LAYER_COLORS[key] || 'slate';
const layerBarClass = key => LAYER_BAR_CLASSES[key] || 'fill-n-slate-9';

const sampleTabs = computed(() => [
  {
    key: 'divergent',
    label: t('TRACKING_AUDIT.SAMPLES.TABS.DIVERGENT', {
      count: formatCount(summary.value.divergent_count),
    }),
  },
  {
    key: 'unknown',
    label: t('TRACKING_AUDIT.SAMPLES.TABS.UNKNOWN', {
      count: formatCount(summary.value.unknown_conversations),
    }),
  },
  {
    key: 'unresolved_lid',
    label: t('TRACKING_AUDIT.SAMPLES.TABS.UNRESOLVED_LID', {
      count: formatCount(summary.value.unresolved_lid_count),
    }),
  },
  {
    key: 'conflicts',
    label: t('TRACKING_AUDIT.SAMPLES.TABS.CONFLICTS', {
      count: formatCount(quality.value.conflicting_signals_count),
    }),
  },
  {
    key: 'unverified_ref',
    label: t('TRACKING_AUDIT.SAMPLES.TABS.UNVERIFIED_REF', {
      count: formatCount(quality.value.unverified_ref_code_count),
    }),
  },
]);

const activeSampleList = computed(
  () => samples.value[activeSampleTab.value] || []
);

const conversationHref = displayId => {
  if (!displayId) return '';
  return frontendURL(
    conversationUrl({
      accountId: route.params.accountId,
      id: displayId,
    })
  );
};

const openFunnelSettings = () => {
  router?.push({ name: 'funnel_tracking_settings' });
};

const onDateRangeChange = ([startDate, endDate, rangeType]) => {
  dateRange.value = [startDate, endDate];
  selectedRangeType.value = rangeType || DATE_RANGE_TYPES.CUSTOM_RANGE;
};

const resetFilters = () => {
  selectedInboxId.value = '';
};

const fetchAudit = async () => {
  hasError.value = false;
  try {
    const response = await run(async signal => {
      const result = await ReportsAPI.getTrackingAuditReport({
        from: from.value,
        to: to.value,
        inboxIds: normalizedInboxIds.value,
        signal,
      });
      return signal.aborted ? null : result;
    });
    if (!response) return;
    auditData.value = response.data || createEmptyAuditData();
  } catch {
    hasError.value = true;
    auditData.value = createEmptyAuditData();
    useAlert(t('TRACKING_AUDIT.ERRORS.FETCH_FAILED'));
  }
};

watch([from, to, selectedInboxId], fetchAudit, { immediate: true });

onMounted(() => {
  store.dispatch('inboxes/get');
});
</script>

<template>
  <div class="flex flex-col gap-6 pb-8">
    <ReportHeader
      :header-title="t('TRACKING_AUDIT.HEADER')"
      :header-description="t('TRACKING_AUDIT.DESCRIPTION')"
    />

    <section
      class="flex flex-wrap items-center gap-3 rounded-xl bg-n-solid-2 p-4 shadow outline-1 outline outline-n-container"
    >
      <WootDatePicker
        v-model:date-range="dateRange"
        v-model:range-type="selectedRangeType"
        @date-range-changed="onDateRangeChange"
      />
      <Select
        v-model="selectedInboxId"
        :options="inboxOptions"
        :aria-label="t('TRACKING_AUDIT.FILTERS.INBOX_LABEL')"
        data-test-id="audit-inbox-filter"
      />
      <V4Button
        v-if="hasActiveFilters"
        variant="ghost"
        color="slate"
        size="sm"
        :label="t('TRACKING_AUDIT.FILTERS.CLEAR_FILTERS')"
        data-test-id="audit-reset-filters"
        @click="resetFilters"
      />
    </section>

    <Banner
      v-if="hasError"
      color="ruby"
      role="alert"
      :action-label="t('TRACKING_AUDIT.ERRORS.RETRY')"
      :is-loading="isPending"
      @action="fetchAudit"
    >
      {{ t('TRACKING_AUDIT.ERRORS.FETCH_FAILED') }}
    </Banner>

    <section
      class="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4"
      data-test-id="audit-kpi-grid"
    >
      <div
        v-for="card in kpiCards"
        :key="card.key"
        data-test-id="audit-kpi-card"
        class="flex flex-col justify-between gap-2 rounded-xl bg-n-solid-2 p-4 outline outline-1 outline-n-container"
      >
        <h3 class="m-0 text-sm font-medium text-n-slate-11">
          {{ card.label }}
        </h3>
        <p
          data-test-id="audit-kpi-value"
          class="m-0 text-2xl font-semibold tabular-nums text-n-slate-12"
        >
          {{ card.value }}
        </p>
        <p class="m-0 text-xs text-n-slate-10">
          {{ card.subtitle }}
        </p>
      </div>
    </section>

    <section
      class="rounded-xl bg-n-solid-2 p-5 shadow outline-1 outline outline-n-container"
      data-test-id="audit-layers-section"
    >
      <h2 class="m-0 mb-4 text-heading-3 text-n-slate-12">
        {{ t('TRACKING_AUDIT.LAYERS.TITLE') }}
      </h2>

      <div
        v-if="isPending"
        data-test-id="audit-loading"
        class="flex h-36 items-center justify-center gap-2 text-sm text-n-slate-11"
      >
        <Spinner :size="20" />
        <span>{{ t('TRACKING_AUDIT.LOADING') }}</span>
      </div>

      <div
        v-else-if="
          layers.length === 0 || Number(summary.total_conversations || 0) === 0
        "
        data-test-id="audit-layers-empty"
        class="flex h-32 items-center justify-center text-sm text-n-slate-11"
      >
        {{ t('TRACKING_AUDIT.LAYERS.EMPTY') }}
      </div>

      <div v-else class="flex flex-col gap-3">
        <div
          v-for="layer in layers"
          :key="layer.key"
          data-test-id="audit-layer-row"
          class="flex flex-col gap-1.5"
        >
          <div
            class="flex flex-wrap items-center justify-between gap-2 text-sm"
          >
            <div class="flex items-center gap-2">
              <span class="font-medium text-n-slate-12">
                {{ layerLabel(layer.key) }}
              </span>
              <Label
                compact
                :color="layerColor(layer.key)"
                :label="
                  t('TRACKING_AUDIT.LAYERS.CONFIDENCE', {
                    value: layer.confidence,
                  })
                "
              />
            </div>
            <div class="flex items-center gap-3 tabular-nums text-n-slate-11">
              <span class="font-medium text-n-slate-12">
                {{ formatCount(layer.count) }}
              </span>
              <span class="w-12 text-end text-xs">
                {{ formatRate(layer.percentage) }}
              </span>
            </div>
          </div>
          <svg
            viewBox="0 0 100 6"
            preserveAspectRatio="none"
            class="h-1.5 w-full overflow-hidden rounded-full"
            aria-hidden="true"
          >
            <rect x="0" y="0" width="100" height="6" class="fill-n-slate-3" />
            <rect
              x="0"
              y="0"
              :width="clampPercent(layer.percentage)"
              height="6"
              :class="layerBarClass(layer.key)"
            />
          </svg>
        </div>
      </div>
    </section>

    <section
      class="rounded-xl bg-n-solid-2 p-5 shadow outline-1 outline outline-n-container"
      data-test-id="audit-quality-section"
    >
      <h2 class="m-0 mb-4 text-heading-3 text-n-slate-12">
        {{ t('TRACKING_AUDIT.QUALITY.TITLE') }}
      </h2>
      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        <div
          v-for="card in qualityCards"
          :key="card.key"
          data-test-id="audit-quality-card"
          class="flex flex-col justify-between gap-1.5 rounded-lg bg-n-alpha-1 p-3.5"
        >
          <span class="text-xs font-medium text-n-slate-11">
            {{ card.label }}
          </span>
          <span class="text-lg font-semibold tabular-nums text-n-slate-12">
            {{ card.value }}
          </span>
          <span class="text-xs text-n-slate-10">
            {{ card.subtitle }}
          </span>
        </div>
      </div>
    </section>

    <section
      class="overflow-hidden rounded-xl bg-n-solid-2 shadow outline-1 outline outline-n-container"
      data-test-id="audit-matrix-section"
    >
      <div class="border-b border-n-weak px-5 py-4">
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('TRACKING_AUDIT.MATRIX.TITLE') }}
        </h2>
      </div>

      <div
        v-if="isPending"
        class="flex h-36 items-center justify-center gap-2 text-sm text-n-slate-11"
      >
        <Spinner :size="20" />
        <span>{{ t('TRACKING_AUDIT.LOADING') }}</span>
      </div>

      <div v-else-if="matrix.configured === false" class="p-5">
        <Banner
          color="blue"
          data-test-id="audit-matrix-unconfigured"
          :action-label="t('TRACKING_AUDIT.MATRIX.CONFIGURE_ACTION')"
          @action="openFunnelSettings"
        >
          {{ t('TRACKING_AUDIT.MATRIX.UNCONFIGURED') }}
        </Banner>
      </div>

      <div
        v-else-if="(matrix.cells || []).length === 0"
        data-test-id="audit-matrix-empty"
        class="flex h-36 items-center justify-center px-6 text-center text-sm text-n-slate-11"
      >
        {{ t('TRACKING_AUDIT.MATRIX.EMPTY') }}
      </div>

      <div v-else class="overflow-x-auto">
        <table class="min-w-full divide-y divide-n-weak">
          <thead class="bg-n-slate-2">
            <tr>
              <th
                scope="col"
                class="px-5 py-3 text-start text-xs font-medium uppercase tracking-wide text-n-slate-11"
              >
                {{ t('TRACKING_AUDIT.MATRIX.TRACKED_HEADER') }}
              </th>
              <th
                scope="col"
                class="px-5 py-3 text-start text-xs font-medium uppercase tracking-wide text-n-slate-11"
              >
                {{ t('TRACKING_AUDIT.MATRIX.MANUAL_HEADER') }}
              </th>
              <th
                scope="col"
                class="px-5 py-3 text-start text-xs font-medium uppercase tracking-wide text-n-slate-11"
              >
                {{ t('TRACKING_AUDIT.MATRIX.STATUS_HEADER') }}
              </th>
              <th
                scope="col"
                class="px-5 py-3 text-end text-xs font-medium uppercase tracking-wide text-n-slate-11"
              >
                {{ t('TRACKING_AUDIT.MATRIX.COUNT_HEADER') }}
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-n-weak text-sm text-n-slate-12">
            <tr
              v-for="cell in matrix.cells"
              :key="`${cell.tracked_origin}-${cell.manual_origin}`"
              data-test-id="audit-matrix-row"
              class="hover:bg-n-alpha-1"
            >
              <td class="px-5 py-3 font-medium">
                {{ cell.tracked_origin }}
              </td>
              <td class="px-5 py-3 text-n-slate-11">
                {{ cell.manual_origin }}
              </td>
              <td class="px-5 py-3">
                <Label
                  compact
                  :color="cell.aligned ? 'teal' : 'amber'"
                  :label="
                    cell.aligned
                      ? t('TRACKING_AUDIT.MATRIX.ALIGNED')
                      : t('TRACKING_AUDIT.MATRIX.DIVERGENT')
                  "
                />
              </td>
              <td class="px-5 py-3 text-end font-medium tabular-nums">
                {{ formatCount(cell.count) }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>

    <section
      class="overflow-hidden rounded-xl bg-n-solid-2 shadow outline-1 outline outline-n-container"
      data-test-id="audit-samples-section"
    >
      <div
        class="flex flex-wrap items-center justify-between gap-3 border-b border-n-weak px-5 py-4"
      >
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('TRACKING_AUDIT.SAMPLES.TITLE') }}
        </h2>

        <div
          role="tablist"
          :aria-label="t('TRACKING_AUDIT.SAMPLES.TABS_ARIA')"
          class="inline-flex flex-wrap items-center gap-1 rounded-lg bg-n-slate-3 p-1"
          data-test-id="audit-sample-tabs"
        >
          <button
            v-for="tab in sampleTabs"
            :id="`audit-sample-tab-${tab.key}`"
            :key="tab.key"
            type="button"
            role="tab"
            :aria-selected="activeSampleTab === tab.key"
            :aria-controls="`audit-sample-panel-${tab.key}`"
            :data-test-id="`audit-sample-tab-${tab.key}`"
            class="rounded-md px-3 py-1.5 text-xs font-medium transition-colors"
            :class="
              activeSampleTab === tab.key
                ? 'bg-n-solid-1 text-n-slate-12 shadow-sm'
                : 'text-n-slate-11 hover:text-n-slate-12'
            "
            @click="activeSampleTab = tab.key"
          >
            {{ tab.label }}
          </button>
        </div>
      </div>

      <div
        :id="`audit-sample-panel-${activeSampleTab}`"
        role="tabpanel"
        :aria-labelledby="`audit-sample-tab-${activeSampleTab}`"
      >
        <div
          v-if="isPending"
          class="flex h-36 items-center justify-center gap-2 text-sm text-n-slate-11"
        >
          <Spinner :size="20" />
          <span>{{ t('TRACKING_AUDIT.LOADING') }}</span>
        </div>

        <div
          v-else-if="activeSampleList.length === 0"
          data-test-id="audit-samples-empty"
          class="flex h-36 items-center justify-center px-6 text-center text-sm text-n-slate-11"
        >
          {{ t('TRACKING_AUDIT.SAMPLES.EMPTY') }}
        </div>

        <ul v-else class="m-0 divide-y divide-n-weak p-0 list-none">
          <li
            v-for="item in activeSampleList"
            :key="`${activeSampleTab}-${item.id}`"
            data-test-id="audit-sample-row"
          >
            <a
              :href="conversationHref(item.display_id)"
              data-test-id="audit-sample-link"
              class="flex flex-wrap items-center justify-between gap-3 px-5 py-3.5 text-sm text-n-slate-12 no-underline transition-colors hover:bg-n-alpha-1"
            >
              <div class="flex min-w-0 flex-col gap-1">
                <div class="flex flex-wrap items-center gap-2">
                  <span class="font-semibold tabular-nums text-n-blue-11">
                    {{ `#${item.display_id}` }}
                  </span>
                  <span class="truncate font-medium">
                    {{
                      item.contact_name ||
                      t('TRACKING_AUDIT.SAMPLES.UNKNOWN_CONTACT')
                    }}
                  </span>
                  <span class="text-xs text-n-slate-10">
                    {{ item.inbox_name }}
                  </span>
                  <span class="text-xs text-n-slate-10">
                    {{
                      item.assignee_name ||
                      t('TRACKING_AUDIT.SAMPLES.UNASSIGNED')
                    }}
                  </span>
                </div>

                <div
                  v-if="activeSampleTab === 'divergent'"
                  class="flex flex-wrap items-center gap-2 text-xs"
                >
                  <Label
                    compact
                    color="blue"
                    :label="`${t('TRACKING_AUDIT.SAMPLES.TRACKED_LABEL')}: ${item.tracked_origin}`"
                  />
                  <Label
                    compact
                    color="amber"
                    :label="`${t('TRACKING_AUDIT.SAMPLES.MANUAL_LABEL')}: ${item.manual_origin}`"
                  />
                </div>

                <div
                  v-else-if="activeSampleTab === 'unknown'"
                  class="flex flex-wrap items-center gap-1.5 text-xs text-n-slate-10"
                >
                  <template v-if="(item.labels || []).length">
                    <Label
                      v-for="lbl in item.labels"
                      :key="lbl"
                      compact
                      color="slate"
                      :label="lbl"
                    />
                  </template>
                  <span v-else>{{
                    t('TRACKING_AUDIT.SAMPLES.NO_LABELS')
                  }}</span>
                </div>

                <div
                  v-else-if="activeSampleTab === 'conflicts'"
                  class="flex flex-wrap items-center gap-2 text-xs"
                >
                  <Label
                    v-if="item.origin_label"
                    compact
                    color="blue"
                    :label="item.origin_label"
                  />
                  <Label
                    v-if="item.ad_conflict"
                    compact
                    color="amber"
                    :label="t('TRACKING_AUDIT.SAMPLES.AD_CONFLICT_BADGE')"
                  />
                  <Label
                    v-if="item.timing_anomaly"
                    compact
                    color="ruby"
                    :label="t('TRACKING_AUDIT.SAMPLES.TIMING_ANOMALY_BADGE')"
                  />
                </div>

                <div
                  v-else-if="activeSampleTab === 'unverified_ref'"
                  class="flex flex-wrap items-center gap-2 text-xs text-n-slate-11"
                >
                  <Label
                    v-if="item.ref_code"
                    compact
                    color="amber"
                    :label="`#${item.ref_code}`"
                  />
                  <Label
                    v-if="item.origin_label"
                    compact
                    color="slate"
                    :label="item.origin_label"
                  />
                </div>

                <div
                  v-else
                  class="flex flex-wrap items-center gap-2 text-xs text-n-slate-11"
                >
                  <span class="font-mono">{{ item.lid_identifier }}</span>
                  <Label
                    v-if="item.origin_label"
                    compact
                    color="slate"
                    :label="item.origin_label"
                  />
                </div>
              </div>

              <span
                class="inline-flex shrink-0 items-center gap-1 text-xs font-medium text-n-blue-11"
              >
                <span>{{ t('TRACKING_AUDIT.SAMPLES.OPEN_CONVERSATION') }}</span>
                <Icon icon="i-lucide-arrow-up-right" class="size-3.5" />
              </span>
            </a>
          </li>
        </ul>
      </div>
    </section>
  </div>
</template>
