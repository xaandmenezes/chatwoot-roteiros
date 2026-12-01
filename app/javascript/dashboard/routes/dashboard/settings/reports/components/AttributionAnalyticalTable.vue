<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import PaginationFooter from 'dashboard/components-next/pagination/PaginationFooter.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';

const props = defineProps({
  activeView: {
    type: String,
    required: true,
  },
  rows: {
    type: Array,
    default: () => [],
  },
  isPending: {
    type: Boolean,
    default: false,
  },
  sortBy: {
    type: String,
    default: 'conversations_count',
  },
  sortOrder: {
    type: String,
    default: 'desc',
  },
  page: {
    type: Number,
    default: 1,
  },
  perPage: {
    type: Number,
    default: 25,
  },
  totalRows: {
    type: Number,
    default: 0,
  },
  dateMode: {
    type: String,
    default: 'cohort',
  },
});

const emit = defineEmits(['selectTab', 'sort', 'pageChange', 'drilldown']);

const { t } = useI18n();

const ORIGIN_TYPE_COLORS = {
  tracked_link: 'teal',
  ad: 'blue',
  text_rule: 'amber',
  tag: 'iris',
  unknown: 'slate',
};

const tabs = computed(() => [
  { key: 'origin', label: t('ATTRIBUTION_REPORTS.TABLE.TABS.ORIGIN') },
  { key: 'campaigns', label: t('ATTRIBUTION_REPORTS.TABLE.TABS.CAMPAIGNS') },
  {
    key: 'first_touch_bridge',
    label: t('ATTRIBUTION_REPORTS.TABLE.TABS.FIRST_TOUCH_BRIDGE'),
  },
  { key: 'passeio', label: t('ATTRIBUTION_REPORTS.TABLE.TABS.PASSEIO') },
  {
    key: 'travel_month',
    label: t('ATTRIBUTION_REPORTS.TABLE.TABS.TRAVEL_MONTH'),
  },
]);

const primaryHeaderLabel = computed(() => {
  const map = {
    origin: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.ORIGIN'),
    campaigns: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CAMPAIGN_CREATIVE'),
    first_touch_bridge: t(
      'ATTRIBUTION_REPORTS.TABLE.HEADERS.FIRST_TOUCH_BRIDGE'
    ),
    passeio: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.PASSEIO'),
    travel_month: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.TRAVEL_MONTH'),
  };
  return map[props.activeView] || t('ATTRIBUTION_REPORTS.TABLE.HEADERS.ORIGIN');
});

const showTypeColumn = computed(
  () => props.activeView === 'origin' || props.activeView === 'campaigns'
);

const columns = computed(() => {
  const base = [
    {
      key: 'primary',
      label: primaryHeaderLabel.value,
      sortKey: 'label',
      alignEnd: false,
    },
  ];

  if (showTypeColumn.value) {
    base.push({
      key: 'origin_type',
      label:
        props.activeView === 'campaigns'
          ? t('ATTRIBUTION_REPORTS.TABLE.HEADERS.ORIGIN')
          : t('ATTRIBUTION_REPORTS.TABLE.HEADERS.ORIGIN_TYPE'),
      sortKey: null,
      alignEnd: false,
    });
  }

  return [
    ...base,
    {
      key: 'conversations',
      label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CONVERSATIONS'),
      sortKey: 'conversations_count',
      alignEnd: true,
    },
    {
      key: 'open_quote',
      label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.OPEN_QUOTE'),
      sortKey: 'open_quote_count',
      alignEnd: true,
    },
    {
      key: 'converted',
      label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CONVERTED'),
      sortKey: 'converted_count',
      alignEnd: true,
    },
    {
      key: 'conversion_rate',
      label: t('ATTRIBUTION_REPORTS.TABLE.HEADERS.CVR'),
      sortKey: 'conversion_rate',
      alignEnd: true,
    },
  ];
});

const formatCount = value => Number(value || 0).toLocaleString();
const formatRate = value => `${Number(Number(value || 0).toFixed(1))}%`;
const clampPercent = value => Math.min(Math.max(Number(value) || 0, 0), 100);

const originTypeLabel = originType => {
  const labels = {
    tracked_link: t('ATTRIBUTION_REPORTS.TABLE.ORIGIN_TYPES.TRACKED_LINK'),
    ad: t('ATTRIBUTION_REPORTS.TABLE.ORIGIN_TYPES.AD'),
    text_rule: t('ATTRIBUTION_REPORTS.TABLE.ORIGIN_TYPES.TEXT_RULE'),
    tag: t('ATTRIBUTION_REPORTS.TABLE.ORIGIN_TYPES.TAG'),
    unknown: t('ATTRIBUTION_REPORTS.TABLE.ORIGIN_TYPES.UNKNOWN'),
  };
  return labels[originType] || labels.unknown;
};

const originTypeColor = originType =>
  ORIGIN_TYPE_COLORS[originType] || ORIGIN_TYPE_COLORS.unknown;

const primaryTitle = row => {
  if (props.activeView === 'origin') {
    return (
      row.origin_label || t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_ORIGIN')
    );
  }
  if (props.activeView === 'campaigns') {
    return (
      row.campaign_label || t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_CAMPAIGN')
    );
  }
  if (props.activeView === 'first_touch_bridge') {
    const firstTouch =
      row.first_touch_label ||
      t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_FIRST_TOUCH');
    const bridge =
      row.bridge_label || t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_BRIDGE');
    return `${firstTouch} → ${bridge}`;
  }
  if (props.activeView === 'passeio') {
    return row.passeio || t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_PASSEIO');
  }
  return (
    row.travel_month || t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_TRAVEL_MONTH')
  );
};

const sortIcon = columnKey => {
  if (props.sortBy !== columnKey) return 'i-lucide-arrow-up-down';
  return props.sortOrder === 'asc'
    ? 'i-lucide-arrow-up'
    : 'i-lucide-arrow-down';
};

const ariaSortFor = col => {
  if (!col.sortKey) return undefined;
  if (props.sortBy !== col.sortKey) return 'none';
  return props.sortOrder === 'asc' ? 'ascending' : 'descending';
};

const rowKey = (row, index) =>
  `${props.activeView}-${row.label || 'empty'}-${row.origin_type || ''}-${row.content_label || ''}-${index}`;

const openDrilldown = (row, stageRole = 'all') => {
  emit('drilldown', {
    row,
    title: primaryTitle(row),
    stageRole,
  });
};
</script>

<template>
  <section
    class="overflow-hidden rounded-xl bg-n-solid-2 shadow outline-1 outline outline-n-container"
  >
    <div
      class="flex flex-wrap items-center justify-between gap-3 border-b border-n-weak px-5 py-4"
    >
      <h2 class="m-0 text-heading-3 text-n-slate-12">
        {{ t('ATTRIBUTION_REPORTS.TABLE.TITLE') }}
      </h2>

      <div
        role="tablist"
        :aria-label="t('ATTRIBUTION_REPORTS.TABLE.TABS_ARIA')"
        class="inline-flex flex-wrap items-center gap-1 rounded-lg bg-n-slate-3 p-1"
        data-test-id="analytical-view-tabs"
      >
        <button
          v-for="tab in tabs"
          :key="tab.key"
          type="button"
          role="tab"
          :aria-selected="activeView === tab.key"
          :data-test-id="`analytical-tab-${tab.key}`"
          class="rounded-md px-3 py-1.5 text-xs font-medium transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
          :class="
            activeView === tab.key
              ? 'bg-n-solid-1 text-n-slate-12 shadow-sm'
              : 'text-n-slate-11 hover:text-n-slate-12'
          "
          @click="emit('selectTab', tab.key)"
        >
          {{ tab.label }}
        </button>
      </div>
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
              v-for="col in columns"
              :key="col.key"
              scope="col"
              :aria-sort="ariaSortFor(col)"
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
                @click="emit('sort', col.sortKey)"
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
            :key="rowKey(row, index)"
            class="cursor-pointer transition-colors hover:bg-n-alpha-1"
            data-test-id="attribution-table-row"
            @click="openDrilldown(row, 'all')"
          >
            <td class="min-w-64 px-5 py-3.5 text-start">
              <div class="flex items-center justify-between gap-2">
                <button
                  type="button"
                  data-test-id="row-drilldown-trigger"
                  :title="t('ATTRIBUTION_REPORTS.TABLE.DRILLDOWN_HINT')"
                  class="truncate text-start font-medium text-n-slate-12 hover:text-n-blue-11 hover:underline focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
                  @click.stop="openDrilldown(row, 'all')"
                >
                  {{ primaryTitle(row) }}
                </button>
                <span
                  class="shrink-0 text-xs tabular-nums text-n-slate-10"
                  data-test-id="row-share"
                >
                  {{ formatRate(row.share_of_total) }}
                </span>
              </div>
              <div
                v-if="activeView === 'campaigns' && row.content_label"
                class="mt-0.5 truncate text-xs text-n-slate-11"
                data-test-id="row-content-label"
              >
                {{ row.content_label }}
              </div>
              <svg
                viewBox="0 0 100 5"
                preserveAspectRatio="none"
                class="mt-2 h-1.5 w-full overflow-hidden rounded-full"
                aria-hidden="true"
                data-test-id="row-proportional-bar"
              >
                <rect
                  x="0"
                  y="0"
                  width="100"
                  height="5"
                  class="fill-n-slate-3"
                />
                <rect
                  x="0"
                  y="0"
                  :width="clampPercent(row.share_of_total)"
                  height="5"
                  class="fill-n-blue-9"
                />
              </svg>
            </td>

            <td
              v-if="showTypeColumn"
              class="whitespace-nowrap px-5 py-3.5 text-start"
            >
              <div class="flex flex-col items-start gap-1">
                <span
                  v-if="activeView === 'campaigns'"
                  class="text-xs font-medium text-n-slate-12"
                >
                  {{
                    row.origin_label ||
                    t('ATTRIBUTION_REPORTS.TABLE.FALLBACKS.NO_ORIGIN')
                  }}
                </span>
                <Label
                  compact
                  data-test-id="row-origin-type-badge"
                  :color="originTypeColor(row.origin_type)"
                  :label="originTypeLabel(row.origin_type)"
                />
              </div>
            </td>

            <td
              class="whitespace-nowrap px-5 py-3.5 text-end font-medium tabular-nums text-n-slate-12"
            >
              {{ formatCount(row.conversations_count) }}
            </td>

            <td class="whitespace-nowrap px-5 py-3.5 text-end tabular-nums">
              <button
                v-if="row.open_quote_count > 0 && dateMode !== 'closed_at'"
                type="button"
                data-test-id="row-open-quote-trigger"
                class="inline-flex flex-col items-end rounded px-1 py-0.5 text-n-amber-11 hover:bg-n-amber-3 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
                @click.stop="openDrilldown(row, 'open_quote')"
              >
                <span class="font-medium">{{
                  formatCount(row.open_quote_count)
                }}</span>
                <span class="text-xs text-n-slate-10">{{
                  formatRate(row.open_quote_rate)
                }}</span>
              </button>
              <div v-else class="flex flex-col items-end text-n-slate-11">
                <span>{{ formatCount(row.open_quote_count) }}</span>
                <span class="text-xs text-n-slate-10">{{
                  formatRate(row.open_quote_rate)
                }}</span>
              </div>
            </td>

            <td class="whitespace-nowrap px-5 py-3.5 text-end tabular-nums">
              <button
                v-if="row.converted_count > 0"
                type="button"
                data-test-id="row-converted-trigger"
                class="inline-flex flex-col items-end rounded px-1 py-0.5 text-n-teal-11 hover:bg-n-teal-3 focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
                @click.stop="openDrilldown(row, 'converted')"
              >
                <span class="font-medium">{{
                  formatCount(row.converted_count)
                }}</span>
                <span class="text-xs text-n-teal-10">{{
                  formatRate(row.conversion_rate)
                }}</span>
              </button>
              <div v-else class="flex flex-col items-end text-n-slate-11">
                <span>{{ formatCount(row.converted_count) }}</span>
                <span class="text-xs text-n-slate-10">{{
                  formatRate(row.conversion_rate)
                }}</span>
              </div>
            </td>

            <td
              class="whitespace-nowrap px-5 py-3.5 text-end font-medium tabular-nums text-n-slate-12"
            >
              {{ formatRate(row.conversion_rate) }}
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
      @update:current-page="emit('pageChange', $event)"
    />
  </section>
</template>
