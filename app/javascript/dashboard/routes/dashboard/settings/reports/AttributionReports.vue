<script setup>
import { computed, onMounted, ref, shallowRef, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { addDays, format, fromUnixTime, subDays } from 'date-fns';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import ReportsAPI from 'dashboard/api/reports';
import { DATE_RANGE_TYPES } from 'dashboard/components/ui/DatePicker/helpers/DatePickerHelper';
import { getUnixStartOfDay, getUnixEndOfDay } from 'helpers/DateHelper';
import {
  downloadCsvFile,
  generateFileName,
} from 'dashboard/helper/downloadHelper';
import WootDatePicker from 'dashboard/components/ui/DatePicker/DatePicker.vue';
import V4Button from 'dashboard/components-next/button/Button.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import BarChart from 'shared/components/charts/BarChart.vue';
import ReportHeader from './components/ReportHeader.vue';
import ReportMetricCard from './components/ReportMetricCard.vue';

const DEFAULT_PER_PAGE = 25;
const DEFAULT_SORT_BY = 'conversations_count';
const DEFAULT_SORT_ORDER = 'desc';

const CHANNEL_COLOR_MAP = {
  meta_ads: 'blue',
  tracked_link: 'teal',
  untracked: 'slate',
};

const createEmptyReportData = () => ({
  summary: {
    total_conversations: 0,
    attributed_conversations: 0,
    untracked_conversations: 0,
    attribution_rate: 0,
    open_conversations: 0,
    resolved_conversations: 0,
    by_channel: {
      meta_ads: 0,
      tracked_link: 0,
      untracked: 0,
    },
  },
  timeseries: [],
  rows: [],
  meta: {
    total_rows: 0,
    page: 1,
    per_page: DEFAULT_PER_PAGE,
  },
});

const { t } = useI18n();
const store = useStore();
const { run, isPending } = useAbortableRequest();

const inboxes = useMapGetter('inboxes/getInboxes');
const agents = useMapGetter('agents/getAgents');
const labels = useMapGetter('labels/getLabels');

const dateRange = ref([subDays(new Date(), 6), new Date()]);
const selectedRangeType = shallowRef(DATE_RANGE_TYPES.LAST_7_DAYS);
const groupBy = shallowRef('day');
const loadedGroupBy = shallowRef('day');
const attributionScope = shallowRef('session');
const originChannel = shallowRef('all');
const selectedInboxId = shallowRef('');
const selectedAgentId = shallowRef('');
const selectedLabel = shallowRef('');
const sortBy = shallowRef(DEFAULT_SORT_BY);
const sortOrder = shallowRef(DEFAULT_SORT_ORDER);
const page = shallowRef(1);
const perPage = shallowRef(DEFAULT_PER_PAGE);
const isExporting = shallowRef(false);
const hasError = shallowRef(false);
const reportData = ref(createEmptyReportData());

const from = computed(() => getUnixStartOfDay(dateRange.value[0]));
const to = computed(() => getUnixEndOfDay(dateRange.value[1]));

const normalizedOriginChannel = computed(() =>
  originChannel.value && originChannel.value !== 'all'
    ? originChannel.value
    : undefined
);

const normalizedInboxIds = computed(() =>
  selectedInboxId.value ? [Number(selectedInboxId.value)] : undefined
);

const normalizedAssigneeId = computed(() =>
  selectedAgentId.value ? Number(selectedAgentId.value) : undefined
);

const normalizedLabel = computed(() => selectedLabel.value || undefined);

const scopeOptions = computed(() => [
  { value: 'session', label: t('ATTRIBUTION_REPORTS.FILTERS.SCOPES.SESSION') },
  {
    value: 'first_touch',
    label: t('ATTRIBUTION_REPORTS.FILTERS.SCOPES.FIRST_TOUCH'),
  },
]);

const groupByOptions = computed(() => [
  { value: 'day', label: t('ATTRIBUTION_REPORTS.FILTERS.GROUP_BY.DAY') },
  { value: 'week', label: t('ATTRIBUTION_REPORTS.FILTERS.GROUP_BY.WEEK') },
  { value: 'month', label: t('ATTRIBUTION_REPORTS.FILTERS.GROUP_BY.MONTH') },
]);

const channelOptions = computed(() => [
  { value: 'all', label: t('ATTRIBUTION_REPORTS.FILTERS.CHANNELS.ALL') },
  {
    value: 'meta_ads',
    label: t('ATTRIBUTION_REPORTS.FILTERS.CHANNELS.META_ADS'),
  },
  {
    value: 'tracked_link',
    label: t('ATTRIBUTION_REPORTS.FILTERS.CHANNELS.TRACKED_LINK'),
  },
  {
    value: 'untracked',
    label: t('ATTRIBUTION_REPORTS.FILTERS.CHANNELS.UNTRACKED'),
  },
]);

const inboxOptions = computed(() => [
  { value: '', label: t('ATTRIBUTION_REPORTS.FILTERS.ALL_INBOXES') },
  ...(inboxes.value || []).map(inbox => ({
    value: String(inbox.id),
    label: inbox.name,
  })),
]);

const agentOptions = computed(() => [
  { value: '', label: t('ATTRIBUTION_REPORTS.FILTERS.ALL_AGENTS') },
  ...(agents.value || []).map(agent => ({
    value: String(agent.id),
    label: agent.name,
  })),
]);

const labelOptions = computed(() => [
  { value: '', label: t('ATTRIBUTION_REPORTS.FILTERS.ALL_LABELS') },
  ...(labels.value || []).map(item => ({
    value: item.title,
    label: item.title,
  })),
]);

const hasActiveFilters = computed(
  () =>
    attributionScope.value !== 'session' ||
    groupBy.value !== 'day' ||
    originChannel.value !== 'all' ||
    Boolean(selectedInboxId.value) ||
    Boolean(selectedAgentId.value) ||
    Boolean(selectedLabel.value)
);

const summary = computed(() => reportData.value.summary || {});
const rows = computed(() => reportData.value.rows || []);
const totalRows = computed(() =>
  Number(reportData.value.meta?.total_rows || 0)
);

const formatCount = value => Number(value || 0).toLocaleString();
const formatRate = value => `${Number(Number(value || 0).toFixed(1))}%`;
const formatDetailList = (values, totalCount) => {
  const list = values.join(', ');
  const remainingCount = totalCount - values.length;
  return remainingCount > 0
    ? t('ATTRIBUTION_REPORTS.TABLE.LIST_WITH_COUNT', {
        list,
        count: formatCount(remainingCount),
      })
    : list;
};

const kpiCards = computed(() => [
  {
    key: 'total_conversations',
    label: t('ATTRIBUTION_REPORTS.KPIS.TOTAL_CONVERSATIONS.LABEL'),
    value: formatCount(summary.value.total_conversations),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.TOTAL_CONVERSATIONS.INFO'),
  },
  {
    key: 'attributed_conversations',
    label: t('ATTRIBUTION_REPORTS.KPIS.ATTRIBUTED_LEADS.LABEL'),
    value: formatCount(summary.value.attributed_conversations),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.ATTRIBUTED_LEADS.INFO'),
  },
  {
    key: 'attribution_rate',
    label: t('ATTRIBUTION_REPORTS.KPIS.ATTRIBUTION_RATE.LABEL'),
    value: formatRate(summary.value.attribution_rate),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.ATTRIBUTION_RATE.INFO'),
  },
  {
    key: 'meta_ads',
    label: t('ATTRIBUTION_REPORTS.KPIS.META_ADS.LABEL'),
    value: formatCount(summary.value.by_channel?.meta_ads),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.META_ADS.INFO'),
  },
  {
    key: 'tracked_link',
    label: t('ATTRIBUTION_REPORTS.KPIS.TRACKED_LINKS.LABEL'),
    value: formatCount(summary.value.by_channel?.tracked_link),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.TRACKED_LINKS.INFO'),
  },
  {
    key: 'untracked',
    label: t('ATTRIBUTION_REPORTS.KPIS.UNTRACKED.LABEL'),
    value: formatCount(summary.value.by_channel?.untracked),
    infoText: t('ATTRIBUTION_REPORTS.KPIS.UNTRACKED.INFO'),
  },
]);

const formatBucketCategory = timestamp => {
  const bucketDate = fromUnixTime(timestamp);
  if (loadedGroupBy.value === 'week') {
    return `${format(bucketDate, 'dd-MMM')} - ${format(addDays(bucketDate, 6), 'dd-MMM')}`;
  }
  if (loadedGroupBy.value === 'month') {
    return format(bucketDate, 'MMM-yyyy');
  }
  return format(bucketDate, 'dd-MMM');
};

const channelSeries = computed(() => [
  {
    key: 'meta_ads',
    label: t('ATTRIBUTION_REPORTS.CHANNELS.META_ADS'),
    color: 'rgb(var(--blue-9))',
    dotClass: 'bg-n-blue-9',
  },
  {
    key: 'tracked_link',
    label: t('ATTRIBUTION_REPORTS.CHANNELS.TRACKED_LINK'),
    color: 'rgb(var(--teal-9))',
    dotClass: 'bg-n-teal-9',
  },
  {
    key: 'untracked',
    label: t('ATTRIBUTION_REPORTS.CHANNELS.UNTRACKED'),
    color: 'rgb(var(--slate-7))',
    dotClass: 'bg-n-slate-7',
  },
]);

const chartLegend = computed(() => channelSeries.value);

const chartData = computed(() => {
  const buckets = reportData.value.timeseries || [];
  return {
    categories: buckets.map(bucket => formatBucketCategory(bucket.timestamp)),
    series: channelSeries.value.map(channel => ({
      id: channel.key,
      label: channel.label,
      color: channel.color,
      data: buckets.map(bucket => Number(bucket[channel.key] || 0)),
    })),
  };
});

const hasChartData = computed(() =>
  (reportData.value.timeseries || []).some(
    bucket =>
      Number(bucket.total || 0) > 0 ||
      Number(bucket.meta_ads || 0) > 0 ||
      Number(bucket.tracked_link || 0) > 0 ||
      Number(bucket.untracked || 0) > 0
  )
);

const tableColumns = computed(() => [
  {
    key: 'channel',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CHANNEL'),
    sortKey: 'channel',
    alignEnd: false,
  },
  {
    key: 'source_medium',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.SOURCE_MEDIUM'),
    sortKey: null,
    alignEnd: false,
  },
  {
    key: 'campaign',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CAMPAIGN'),
    sortKey: 'campaign',
    alignEnd: false,
  },
  {
    key: 'details',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.DETAILS'),
    sortKey: null,
    alignEnd: false,
  },
  {
    key: 'ref_codes',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.REF_CODES'),
    sortKey: null,
    alignEnd: false,
  },
  {
    key: 'ad_ids',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.AD_IDS'),
    sortKey: null,
    alignEnd: false,
  },
  {
    key: 'conversations',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CONVERSATIONS'),
    sortKey: 'conversations_count',
    alignEnd: true,
  },
  {
    key: 'open',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.OPEN'),
    sortKey: 'open_count',
    alignEnd: true,
  },
  {
    key: 'resolved',
    label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.RESOLVED'),
    sortKey: 'resolved_count',
    alignEnd: true,
  },
]);

const channelLabel = channel => {
  const labelMap = {
    meta_ads: t('ATTRIBUTION_REPORTS.CHANNELS.META_ADS'),
    tracked_link: t('ATTRIBUTION_REPORTS.CHANNELS.TRACKED_LINK'),
    untracked: t('ATTRIBUTION_REPORTS.CHANNELS.UNTRACKED'),
  };
  return labelMap[channel] || t('ATTRIBUTION_REPORTS.CHANNELS.UNTRACKED');
};

const channelColor = channel => CHANNEL_COLOR_MAP[channel] || 'slate';

// The ad id is already listed in the "Ads" column; repeating it under "Content" reads as
// mixed codes with no meaning for the seller.
const contentValue = row => {
  if (!row.content) return t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE');
  return (row.ad_ids || []).includes(row.content)
    ? t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE')
    : row.content;
};

const sortIcon = columnKey => {
  if (sortBy.value !== columnKey) return 'i-lucide-arrow-up-down';
  return sortOrder.value === 'asc'
    ? 'i-lucide-arrow-up'
    : 'i-lucide-arrow-down';
};

const buildQueryPayload = () => ({
  from: from.value,
  to: to.value,
  groupBy: groupBy.value,
  attributionScope: attributionScope.value,
  originChannel: normalizedOriginChannel.value,
  inboxIds: normalizedInboxIds.value,
  assigneeId: normalizedAssigneeId.value,
  label: normalizedLabel.value,
  sortBy: sortBy.value,
  sortOrder: sortOrder.value,
  page: page.value,
  perPage: perPage.value,
});

const fetchReport = async () => {
  hasError.value = false;
  try {
    const response = await run(async signal => {
      const result = await ReportsAPI.getAttributionReport({
        ...buildQueryPayload(),
        signal,
      });
      return signal.aborted ? null : result;
    });
    if (!response) return;
    loadedGroupBy.value = groupBy.value;
    reportData.value = response.data || createEmptyReportData();
  } catch {
    hasError.value = true;
    reportData.value = createEmptyReportData();
    useAlert(t('ATTRIBUTION_REPORTS.ERRORS.FETCH_FAILED'));
  }
};

const onDateRangeChange = ([startDate, endDate, rangeType]) => {
  dateRange.value = [startDate, endDate];
  selectedRangeType.value = rangeType || DATE_RANGE_TYPES.CUSTOM_RANGE;
  page.value = 1;
};

const updateFilter = (key, value) => {
  const filterRefs = {
    attributionScope,
    groupBy,
    originChannel,
    selectedInboxId,
    selectedAgentId,
    selectedLabel,
  };
  if (filterRefs[key]) {
    filterRefs[key].value = value;
  }
  page.value = 1;
};

const resetFilters = () => {
  attributionScope.value = 'session';
  groupBy.value = 'day';
  originChannel.value = 'all';
  selectedInboxId.value = '';
  selectedAgentId.value = '';
  selectedLabel.value = '';
  page.value = 1;
};

const toggleSort = columnKey => {
  if (!columnKey) return;
  if (sortBy.value === columnKey) {
    sortOrder.value = sortOrder.value === 'desc' ? 'asc' : 'desc';
  } else {
    sortBy.value = columnKey;
    sortOrder.value = 'desc';
  }
  page.value = 1;
};

const onPageChange = nextPage => {
  page.value = nextPage;
};

const downloadReport = async () => {
  if (isExporting.value) return;
  isExporting.value = true;
  try {
    const response = await ReportsAPI.downloadAttributionReport({
      from: from.value,
      to: to.value,
      attributionScope: attributionScope.value,
      originChannel: normalizedOriginChannel.value,
      inboxIds: normalizedInboxIds.value,
      assigneeId: normalizedAssigneeId.value,
      label: normalizedLabel.value,
      sortBy: sortBy.value,
      sortOrder: sortOrder.value,
    });
    downloadCsvFile(
      generateFileName({ type: 'attribution', to: to.value }),
      response.data
    );
  } catch {
    useAlert(t('ATTRIBUTION_REPORTS.ERRORS.EXPORT_FAILED'));
  } finally {
    isExporting.value = false;
  }
};

watch(
  [
    from,
    to,
    groupBy,
    attributionScope,
    originChannel,
    selectedInboxId,
    selectedAgentId,
    selectedLabel,
    sortBy,
    sortOrder,
    page,
  ],
  fetchReport,
  { immediate: true }
);

onMounted(() => {
  store.dispatch('inboxes/get');
  store.dispatch('agents/get');
  store.dispatch('labels/get');
});
</script>

<template>
  <div class="flex flex-col gap-6 pb-8">
    <ReportHeader
      :header-title="t('ATTRIBUTION_REPORTS.HEADER')"
      :header-description="t('ATTRIBUTION_REPORTS.DESCRIPTION')"
    >
      <V4Button
        :label="t('ATTRIBUTION_REPORTS.DOWNLOAD_CSV')"
        icon="i-ph-download-simple"
        size="sm"
        :is-loading="isExporting"
        :disabled="isExporting"
        @click="downloadReport"
      />
    </ReportHeader>

    <section
      class="flex flex-wrap items-center gap-3 rounded-xl bg-n-solid-2 p-4 shadow outline-1 outline outline-n-container"
    >
      <WootDatePicker
        v-model:date-range="dateRange"
        v-model:range-type="selectedRangeType"
        @date-range-changed="onDateRangeChange"
      />
      <Select
        :model-value="attributionScope"
        :options="scopeOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.SCOPE_LABEL')"
        data-test-id="attribution-scope-filter"
        @update:model-value="updateFilter('attributionScope', $event)"
      />
      <Select
        :model-value="groupBy"
        :options="groupByOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.GROUP_BY_LABEL')"
        data-test-id="group-by-filter"
        @update:model-value="updateFilter('groupBy', $event)"
      />
      <Select
        :model-value="originChannel"
        :options="channelOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.CHANNEL_LABEL')"
        data-test-id="origin-channel-filter"
        @update:model-value="updateFilter('originChannel', $event)"
      />
      <Select
        :model-value="selectedInboxId"
        :options="inboxOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.INBOX_LABEL')"
        data-test-id="inbox-filter"
        @update:model-value="updateFilter('selectedInboxId', $event)"
      />
      <Select
        :model-value="selectedAgentId"
        :options="agentOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.AGENT_LABEL')"
        data-test-id="agent-filter"
        @update:model-value="updateFilter('selectedAgentId', $event)"
      />
      <Select
        :model-value="selectedLabel"
        :options="labelOptions"
        :aria-label="t('ATTRIBUTION_REPORTS.FILTERS.LABEL_FILTER_LABEL')"
        data-test-id="label-filter"
        @update:model-value="updateFilter('selectedLabel', $event)"
      />
      <V4Button
        v-if="hasActiveFilters"
        variant="ghost"
        color="slate"
        size="sm"
        :label="t('ATTRIBUTION_REPORTS.FILTERS.CLEAR_FILTERS')"
        data-test-id="reset-filters-button"
        @click="resetFilters"
      />
    </section>

    <Banner
      v-if="hasError"
      color="ruby"
      role="alert"
      :action-label="t('ATTRIBUTION_REPORTS.ERRORS.RETRY')"
      :is-loading="isPending"
      @action="fetchReport"
    >
      {{ t('ATTRIBUTION_REPORTS.ERRORS.FETCH_FAILED') }}
    </Banner>

    <section
      class="grid grid-cols-1 gap-4 rounded-xl bg-n-solid-2 p-5 shadow outline-1 outline outline-n-container sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-6"
    >
      <ReportMetricCard
        v-for="card in kpiCards"
        :key="card.key"
        :label="card.label"
        :value="card.value"
        :info-text="card.infoText"
        :disabled="isPending"
      />
    </section>

    <section
      class="rounded-xl bg-n-solid-2 p-5 shadow outline-1 outline outline-n-container"
    >
      <div class="mb-4 flex flex-wrap items-center justify-between gap-3">
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('ATTRIBUTION_REPORTS.CHART.TITLE') }}
        </h2>
        <div class="flex flex-wrap items-center gap-4">
          <div
            v-for="item in chartLegend"
            :key="item.key"
            class="flex items-center gap-1.5 text-xs text-n-slate-11"
          >
            <span class="size-2.5 rounded-full" :class="item.dotClass" />
            <span>{{ item.label }}</span>
          </div>
        </div>
      </div>

      <div
        v-if="isPending"
        data-test-id="chart-loading-skeleton"
        class="h-72 w-full animate-pulse rounded-lg bg-n-slate-3"
        :aria-label="t('ATTRIBUTION_REPORTS.CHART.LOADING')"
      />
      <div
        v-else-if="hasChartData"
        class="min-w-0 h-72"
        data-test-id="attribution-chart-container"
      >
        <BarChart
          :data="chartData"
          :aria-label="t('ATTRIBUTION_REPORTS.CHART.ARIA_LABEL')"
          :height="288"
          stacked
          timeseries
        />
      </div>
      <div
        v-else
        data-test-id="chart-empty-state"
        class="flex h-72 items-center justify-center text-sm text-n-slate-11"
      >
        {{ t('ATTRIBUTION_REPORTS.CHART.EMPTY') }}
      </div>
    </section>

    <section
      class="overflow-hidden rounded-xl bg-n-solid-2 shadow outline-1 outline outline-n-container"
    >
      <div class="border-b border-n-weak px-5 py-4">
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('ATTRIBUTION_REPORTS.TABLE.TITLE') }}
        </h2>
      </div>

      <div
        v-if="isPending"
        data-test-id="table-loading-state"
        class="flex h-48 items-center justify-center gap-2 text-sm text-n-slate-11"
      >
        <Spinner :size="20" />
        <span>{{ t('ATTRIBUTION_REPORTS.TABLE.LOADING') }}</span>
      </div>

      <div
        v-else-if="rows.length === 0"
        data-test-id="table-empty-state"
        class="flex h-48 items-center justify-center px-6 text-center text-sm text-n-slate-11"
      >
        {{ t('ATTRIBUTION_REPORTS.TABLE.EMPTY') }}
      </div>

      <div v-else class="overflow-x-auto">
        <table class="min-w-full divide-y divide-n-weak">
          <thead class="bg-n-slate-2">
            <tr>
              <th
                v-for="col in tableColumns"
                :key="col.key"
                scope="col"
                class="px-5 py-3 text-xs font-medium uppercase tracking-wide text-n-slate-11"
                :class="col.alignEnd ? 'text-end' : 'text-start'"
              >
                <button
                  v-if="col.sortKey"
                  type="button"
                  class="inline-flex items-center gap-1 rounded px-1 py-0.5 text-xs font-medium uppercase tracking-wide text-n-slate-11 hover:text-n-slate-12 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
                  :class="col.alignEnd ? 'ms-auto flex-row-reverse' : ''"
                  :aria-label="
                    t('ATTRIBUTION_REPORTS.TABLE.SORT_ARIA', {
                      column: col.label,
                    })
                  "
                  :data-test-id="`sort-${col.sortKey}`"
                  @click="toggleSort(col.sortKey)"
                >
                  <span>{{ col.label }}</span>
                  <Icon :icon="sortIcon(col.sortKey)" class="size-3.5" />
                </button>
                <span v-else>{{ col.label }}</span>
              </th>
            </tr>
          </thead>
          <tbody class="divide-y divide-n-weak text-sm text-n-slate-12">
            <tr
              v-for="(row, index) in rows"
              :key="`${row.channel}-${row.source}-${row.medium}-${row.campaign}-${row.content}-${index}`"
              class="hover:bg-n-alpha-1"
              data-test-id="attribution-table-row"
            >
              <td class="whitespace-nowrap px-5 py-3.5 text-start">
                <Label
                  compact
                  :color="channelColor(row.channel)"
                  :label="channelLabel(row.channel)"
                />
              </td>
              <td class="px-5 py-3.5 text-start">
                <div class="font-medium text-n-slate-12">
                  {{ row.source || t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE') }}
                </div>
                <div v-if="row.medium" class="text-xs text-n-slate-11">
                  {{ row.medium }}
                </div>
              </td>
              <td class="px-5 py-3.5 text-start text-n-slate-12">
                {{ row.campaign || t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE') }}
              </td>
              <td class="px-5 py-3.5 text-start text-xs text-n-slate-11">
                {{ contentValue(row) }}
              </td>
              <td class="px-5 py-3.5 text-start text-xs text-n-slate-11">
                <template v-if="row.ref_codes_count">
                  {{ formatDetailList(row.ref_codes, row.ref_codes_count) }}
                </template>
                <span v-else>{{
                  t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE')
                }}</span>
              </td>
              <td class="px-5 py-3.5 text-start text-xs text-n-slate-11">
                <template v-if="row.ad_ids_count">
                  {{ formatDetailList(row.ad_ids, row.ad_ids_count) }}
                </template>
                <span v-else>{{
                  t('ATTRIBUTION_REPORTS.TABLE.EMPTY_VALUE')
                }}</span>
              </td>
              <td
                class="whitespace-nowrap px-5 py-3.5 text-end font-medium tabular-nums text-n-slate-12"
              >
                {{ formatCount(row.conversations_count) }}
              </td>
              <td
                class="whitespace-nowrap px-5 py-3.5 text-end tabular-nums text-n-slate-11"
              >
                {{ formatCount(row.open_count) }}
              </td>
              <td
                class="whitespace-nowrap px-5 py-3.5 text-end tabular-nums text-n-slate-11"
              >
                {{ formatCount(row.resolved_count) }}
              </td>
            </tr>
          </tbody>
        </table>
      </div>

      <PaginationFooter
        v-if="totalRows > 0"
        :current-page="page"
        :total-items="totalRows"
        :items-per-page="perPage"
        @update:current-page="onPageChange"
      />
    </section>
  </div>
</template>
