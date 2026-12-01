<script setup>
import { computed, onBeforeUnmount, ref, shallowRef, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import ReportsAPI from 'dashboard/api/reports';
import Button from 'dashboard/components-next/button/Button.vue';
import Label from 'dashboard/components-next/label/Label.vue';
import SidePanel from 'dashboard/components-next/side-panel/SidePanel.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import { useReportDrilldown } from '../composables/useReportDrilldown';
import ReportDrilldownCard from './ReportDrilldownCard.vue';

const props = defineProps({
  open: { type: Boolean, default: false },
  title: { type: String, default: '' },
  requestParams: { type: Object, default: null },
  initialStageRole: { type: String, default: 'all' },
  dateMode: { type: String, default: 'cohort' },
});

const emit = defineEmits(['close']);

const { t } = useI18n();
const panelRef = ref(null);
const stageRole = shallowRef(props.initialStageRole || 'all');

const {
  records,
  meta,
  isFetching,
  isFetchingMore,
  hasError,
  hasRecords,
  hasMore,
  open: openDrilldown,
  close,
  loadMore,
} = useReportDrilldown(params => ReportsAPI.getAttributionDrilldown(params));

const stageOptions = computed(() => {
  const options = [
    {
      value: 'all',
      label: t('ATTRIBUTION_REPORTS.DRILLDOWN.STAGE_FILTERS.ALL'),
    },
  ];
  if (props.dateMode !== 'closed_at') {
    options.push({
      value: 'open_quote',
      label: t('ATTRIBUTION_REPORTS.DRILLDOWN.STAGE_FILTERS.OPEN_QUOTE'),
    });
  }
  options.push({
    value: 'converted',
    label: t('ATTRIBUTION_REPORTS.DRILLDOWN.STAGE_FILTERS.CONVERTED'),
  });
  return options;
});

const subtitle = computed(() => {
  if (meta.value.total_count === undefined) return '';
  return t('ATTRIBUTION_REPORTS.DRILLDOWN.SUBTITLE', {
    count: Number(meta.value.total_count || 0).toLocaleString(),
  });
});

const fetchDrilldown = () => {
  if (!props.requestParams) return;
  openDrilldown({
    ...props.requestParams,
    stageRole: stageRole.value,
  });
};

const selectStageRole = nextRole => {
  if (stageRole.value === nextRole) return;
  stageRole.value = nextRole;
  if (props.open && props.requestParams) {
    fetchDrilldown();
  }
};

const attributionPills = record => {
  const attr = record.attribution || {};
  return [
    ...new Set(
      [
        attr.origin_label,
        attr.campaign_label,
        attr.passeio,
        attr.travel_month,
      ].filter(Boolean)
    ),
  ];
};

onBeforeUnmount(() => {
  close();
});

watch(
  () => [props.open, props.requestParams, props.initialStageRole],
  ([isOpen, nextParams, nextStage], prevValues) => {
    const wasOpen = prevValues?.[0] || false;
    if (!isOpen) {
      if (wasOpen) {
        panelRef.value?.close();
        close();
      }
      return;
    }

    stageRole.value = nextStage || 'all';
    if (!wasOpen) {
      panelRef.value?.open();
    }
    if (nextParams) {
      fetchDrilldown();
    }
  }
);
</script>

<template>
  <SidePanel
    ref="panelRef"
    :title="title"
    width="xl"
    data-test-id="attribution-drilldown-drawer"
    @close="emit('close')"
  >
    <template #header>
      <div class="min-w-0">
        <h3
          class="truncate text-base font-medium text-n-slate-12"
          data-test-id="drilldown-title"
        >
          {{ title }}
        </h3>
        <p
          v-if="subtitle"
          class="mt-1 text-sm text-n-slate-11"
          data-test-id="drilldown-subtitle"
        >
          {{ subtitle }}
        </p>
      </div>
    </template>

    <div
      role="group"
      :aria-label="t('ATTRIBUTION_REPORTS.DRILLDOWN.STAGE_FILTERS.LABEL')"
      class="mb-4 inline-flex items-center gap-1 rounded-lg bg-n-slate-3 p-0.5"
      data-test-id="drilldown-stage-filters"
    >
      <button
        v-for="option in stageOptions"
        :key="option.value"
        type="button"
        :aria-pressed="stageRole === option.value"
        :data-test-id="`drilldown-stage-${option.value}`"
        class="rounded-md px-2.5 py-1 text-xs font-medium transition-colors"
        :class="
          stageRole === option.value
            ? 'bg-n-solid-1 text-n-slate-12 shadow-sm'
            : 'text-n-slate-11 hover:text-n-slate-12'
        "
        @click="selectStageRole(option.value)"
      >
        {{ option.label }}
      </button>
    </div>

    <div
      v-if="isFetching"
      data-test-id="drilldown-loading"
      class="flex h-40 items-center justify-center gap-2 text-sm text-n-slate-11"
    >
      <Spinner />
      <span>{{ t('ATTRIBUTION_REPORTS.DRILLDOWN.LOADING') }}</span>
    </div>

    <div
      v-else-if="hasError"
      data-test-id="drilldown-error"
      class="flex h-40 items-center justify-center text-sm text-n-ruby-11"
    >
      {{ t('ATTRIBUTION_REPORTS.DRILLDOWN.ERROR') }}
    </div>

    <div
      v-else-if="!hasRecords"
      data-test-id="drilldown-empty"
      class="flex h-40 items-center justify-center text-sm text-n-slate-10"
    >
      {{ t('ATTRIBUTION_REPORTS.DRILLDOWN.EMPTY') }}
    </div>

    <div v-else class="flex flex-col gap-3" data-test-id="drilldown-records">
      <div
        v-for="record in records"
        :key="record.conversation?.id || record.occurred_at"
        class="flex flex-col gap-1.5"
        data-test-id="drilldown-record-item"
      >
        <ReportDrilldownCard :record="record" />
        <div
          v-if="attributionPills(record).length"
          class="flex flex-wrap items-center gap-1.5 px-1"
        >
          <Label
            v-for="pill in attributionPills(record)"
            :key="pill"
            compact
            color="slate"
            :label="pill"
          />
        </div>
      </div>

      <Button
        v-if="hasMore"
        faded
        slate
        size="sm"
        class="mx-auto mt-2"
        data-test-id="drilldown-load-more"
        :label="t('ATTRIBUTION_REPORTS.DRILLDOWN.LOAD_MORE')"
        :is-loading="isFetchingMore"
        @click="loadMore"
      />
    </div>
  </SidePanel>
</template>
