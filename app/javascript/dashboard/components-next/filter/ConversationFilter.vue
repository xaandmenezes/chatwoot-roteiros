<script setup>
import { useTemplateRef, onBeforeUnmount, computed, ref, onMounted } from 'vue';
import { useI18n } from 'vue-i18n';
import { useTrack } from 'dashboard/composables';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import { vOnClickOutside } from '@vueuse/components';
import { CONVERSATION_EVENTS } from 'dashboard/helper/AnalyticsHelper/events';
import { useConversationFilterContext } from './provider.js';
import { useSnakeCase } from 'dashboard/composables/useTransformKeys';

import Button from 'next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import ConditionRow from './ConditionRow.vue';

const props = defineProps({
  isFolderView: {
    type: Boolean,
    default: false,
  },
  folderName: {
    type: String,
    default: '',
  },
});

const emit = defineEmits(['applyFilter', 'updateFolder', 'close']);
const { filterTypes, attributeFilterTypes } = useConversationFilterContext();

const filters = defineModel({
  type: Array,
  default: [],
});
const folderNameLocal = ref(props.folderName);

const DEFAULT_FILTER = {
  attributeKey: 'status',
  filterOperator: 'equal_to',
  values: [],
  queryOperator: 'and',
};

const { t } = useI18n();
const store = useStore();
const accountId = useMapGetter('getCurrentAccountId');
const accountLabels = useMapGetter('labels/getLabels');

const quickFiltersStorageKey = computed(
  () => `cw_conversation_quick_filters_${accountId.value || 'default'}`
);
const customQuickFilters = ref([]);
const showSaveQuickFilter = ref(false);
const newQuickFilterName = ref('');

const loadCustomQuickFilters = () => {
  try {
    const raw = localStorage.getItem(quickFiltersStorageKey.value);
    customQuickFilters.value = raw ? JSON.parse(raw) : [];
  } catch {
    customQuickFilters.value = [];
  }
};

const persistCustomQuickFilters = () => {
  try {
    localStorage.setItem(
      quickFiltersStorageKey.value,
      JSON.stringify(customQuickFilters.value)
    );
  } catch {
    // ignore storage errors
  }
};

const matchingLabels = patterns =>
  (accountLabels.value || [])
    .map(l => l.title)
    .filter(title =>
      patterns.some(pat => title.toLowerCase().includes(pat.toLowerCase()))
    );

const toOptionObjects = (attributeKey, rawValues) => {
  const filterDef = (filterTypes.value || []).find(
    f => f.attributeKey === attributeKey
  );
  if (!filterDef || !Array.isArray(filterDef.options)) return rawValues;

  if (filterDef.inputType === 'multiSelect') {
    const list = Array.isArray(rawValues) ? rawValues : [rawValues];
    return list
      .filter(v => v !== null && v !== undefined && v !== '')
      .map(v => {
        const id = typeof v === 'object' ? v.id : v;
        const found = filterDef.options.find(opt => opt.id === id);
        return found
          ? { id: found.id, name: found.name }
          : { id, name: String(id) };
      });
  }

  return rawValues;
};

const applyQuickFilterConditions = conditions => {
  filters.value = conditions.map((c, idx) => ({
    ...c,
    id: `qf-${Date.now()}-${idx}`,
    values: toOptionObjects(
      c.attributeKey,
      Array.isArray(c.values) ? [...c.values] : c.values
    ),
  }));
};

const serializeFilterForStorage = f => {
  let cleanValues = f.values;
  if (Array.isArray(f.values)) {
    cleanValues = f.values.map(v =>
      v && typeof v === 'object' ? { id: v.id, name: v.name } : v
    );
  } else if (f.values && typeof f.values === 'object') {
    cleanValues = { id: f.values.id, name: f.values.name };
  }
  return {
    attributeKey: f.attributeKey,
    filterOperator: f.filterOperator,
    values: cleanValues,
    queryOperator: f.queryOperator || 'and',
  };
};

const applyBuiltInQuickFilter = presetKey => {
  const paidAndBooked = matchingLabels([
    'pago',
    'pagamento',
    'reserva',
    'viari-os',
  ]).map(title => ({ id: title, name: title }));
  const paidOnly = matchingLabels(['pago', 'pagamento']).map(title => ({
    id: title,
    name: title,
  }));
  const quotes = matchingLabels(['orcamento', 'orçamento']).map(title => ({
    id: title,
    name: title,
  }));

  const rows = [
    {
      attributeKey: 'status',
      filterOperator: 'equal_to',
      values: [
        {
          id: 'open',
          name: t('CHAT_LIST.CHAT_STATUS_FILTER_ITEMS.open.TEXT'),
        },
      ],
      queryOperator: 'and',
    },
  ];

  if (presetKey === 'five_days_no_paid') {
    rows.push({
      attributeKey: 'last_activity_at',
      filterOperator: 'days_before',
      values: '5',
      queryOperator: 'and',
    });
    if (paidAndBooked.length > 0) {
      rows.push({
        attributeKey: 'labels',
        filterOperator: 'not_equal_to',
        values: paidAndBooked,
        queryOperator: 'and',
      });
    }
  } else if (presetKey === 'quote_no_reply') {
    rows.push({
      attributeKey: 'last_activity_at',
      filterOperator: 'days_before',
      values: '1',
      queryOperator: 'and',
    });
    if (quotes.length > 0) {
      rows.push({
        attributeKey: 'labels',
        filterOperator: 'equal_to',
        values: quotes,
        queryOperator: 'and',
      });
    }
    if (paidAndBooked.length > 0) {
      rows.push({
        attributeKey: 'labels',
        filterOperator: 'not_equal_to',
        values: paidAndBooked,
        queryOperator: 'and',
      });
    }
  } else if (presetKey === 'three_days_no_paid') {
    rows.push({
      attributeKey: 'last_activity_at',
      filterOperator: 'days_before',
      values: '3',
      queryOperator: 'and',
    });
    if (paidOnly.length > 0) {
      rows.push({
        attributeKey: 'labels',
        filterOperator: 'not_equal_to',
        values: paidOnly,
        queryOperator: 'and',
      });
    }
  }

  applyQuickFilterConditions(rows);
};

const saveCurrentQuickFilter = () => {
  const name = newQuickFilterName.value.trim();
  if (!name || !filters.value.length) return;
  const serialized = filters.value.map(serializeFilterForStorage);
  customQuickFilters.value = [
    ...customQuickFilters.value,
    { id: `custom-${Date.now()}`, name, filters: serialized },
  ];
  persistCustomQuickFilters();
  newQuickFilterName.value = '';
  showSaveQuickFilter.value = false;
};

const removeCustomQuickFilter = id => {
  customQuickFilters.value = customQuickFilters.value.filter(f => f.id !== id);
  persistCustomQuickFilters();
};

onMounted(() => {
  loadCustomQuickFilters();
});

const resetFilter = () => {
  filters.value = [{ ...DEFAULT_FILTER }];
};

const removeFilter = index => {
  if (filters.value.length === 1) {
    resetFilter();
  } else {
    filters.value.splice(index, 1);
  }
};

const addFilter = () => {
  filters.value.push({ ...DEFAULT_FILTER });
};

const conditionsRef = useTemplateRef('conditionsRef');

const isConditionsValid = () => {
  return conditionsRef.value.every(condition => condition.validate());
};

const updateSavedCustomViews = () => {
  if (isConditionsValid()) {
    emit('updateFolder', filters.value, folderNameLocal.value);
  }
};

function validateAndSubmit() {
  if (!isConditionsValid()) {
    return;
  }

  store.dispatch(
    'setConversationFilters',
    useSnakeCase(JSON.parse(JSON.stringify(filters.value)))
  );
  emit('applyFilter', filters.value);
  useTrack(CONVERSATION_EVENTS.APPLY_FILTER, {
    appliedFilters: filters.value.map(filter => ({
      key: filter.attributeKey,
      operator: filter.filterOperator,
      queryOperator: filter.queryOperator,
    })),
  });
}

const filterModalHeaderTitle = computed(() => {
  return !props.isFolderView
    ? t('FILTER.TITLE')
    : t('FILTER.EDIT_CUSTOM_FILTER');
});

onBeforeUnmount(() => emit('close'));
const outsideClickHandler = [
  () => emit('close'),
  { ignore: ['#toggleConversationFilterButton'] },
];
</script>

<template>
  <!-- eslint-disable vue/no-bare-strings-in-template, @intlify/vue-i18n/no-raw-text -->
  <div
    v-on-click-outside="outsideClickHandler"
    class="z-40 w-[min(34rem,calc(100vw-2rem))] lg:w-[750px] overflow-visible border border-n-weak bg-n-alpha-3 backdrop-blur-[100px] shadow-lg rounded-xl p-6 grid gap-5"
  >
    <div class="flex flex-wrap items-center justify-between gap-2">
      <h3 class="text-base font-medium leading-6 text-n-slate-12">
        {{ filterModalHeaderTitle }}
      </h3>

      <div v-if="!props.isFolderView" class="flex items-center gap-1.5">
        <template v-if="showSaveQuickFilter">
          <input
            v-model="newQuickFilterName"
            type="text"
            placeholder="Nome do filtro rápido..."
            class="!m-0 !h-7 !py-0 w-44 px-2.5 rounded-lg border border-n-weak bg-n-solid-1 text-xs text-n-slate-12 focus:outline-none focus:border-n-brand"
            @keyup.enter="saveCurrentQuickFilter"
          />
          <button
            type="button"
            class="h-7 px-2.5 rounded-lg bg-n-brand text-white text-xs font-medium"
            @click="saveCurrentQuickFilter"
          >
            Salvar
          </button>
          <button
            type="button"
            class="h-7 px-2 rounded-lg border border-n-weak text-xs text-n-slate-11"
            @click="showSaveQuickFilter = false"
          >
            Cancelar
          </button>
        </template>
        <button
          v-else
          type="button"
          class="h-7 px-2.5 rounded-lg border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-2"
          @click="showSaveQuickFilter = true"
        >
          + Salvar filtro rápido
        </button>
      </div>
    </div>

    <!-- Filtros rápidos opcionais (preenchem as condições para editar ou aplicar) -->
    <div
      v-if="!props.isFolderView"
      class="flex flex-wrap items-center gap-1.5 pb-4 border-b border-n-weak"
    >
      <span class="text-[11px] font-medium text-n-slate-10 mr-1">
        Filtros rápidos:
      </span>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:border-n-brand hover:text-n-brand transition"
        @click="applyBuiltInQuickFilter('five_days_no_paid')"
      >
        5+ dias sem atividade (sem pago/reserva)
      </button>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:border-n-brand hover:text-n-brand transition"
        @click="applyBuiltInQuickFilter('quote_no_reply')"
      >
        Orçamento sem resposta (+1d)
      </button>
      <button
        type="button"
        class="h-7 px-2.5 rounded-full border border-n-weak bg-n-solid-2 text-xs font-medium text-n-slate-12 hover:border-n-brand hover:text-n-brand transition"
        @click="applyBuiltInQuickFilter('three_days_no_paid')"
      >
        Abertas +3d (sem pago)
      </button>

      <span
        v-for="qf in customQuickFilters"
        :key="qf.id"
        class="inline-flex items-center h-7 rounded-full border border-n-brand/40 bg-n-brand/10 text-xs font-medium text-n-brand overflow-hidden"
      >
        <button
          type="button"
          class="px-2.5 h-full hover:bg-n-brand/15"
          @click="applyQuickFilterConditions(qf.filters)"
        >
          {{ qf.name }}
        </button>
        <button
          type="button"
          class="px-1.5 h-full hover:bg-n-brand/20"
          title="Remover filtro rápido"
          @click="removeCustomQuickFilter(qf.id)"
        >
          ×
        </button>
      </span>
    </div>
    <div v-if="props.isFolderView">
      <div class="border-b border-n-weak pb-6">
        <Input
          v-model="folderNameLocal"
          :label="t('FILTER.FOLDER_LABEL')"
          :placeholder="t('FILTER.INPUT_PLACEHOLDER')"
        />
      </div>
    </div>
    <ul class="grid gap-4 list-none min-w-0">
      <template v-for="(filter, index) in filters" :key="filter.id">
        <ConditionRow
          v-if="index === 0"
          ref="conditionsRef"
          :key="`filter-${filter.attributeKey}-0`"
          v-model:attribute-key="filter.attributeKey"
          v-model:filter-operator="filter.filterOperator"
          v-model:values="filter.values"
          :filter-types="attributeFilterTypes"
          :show-query-operator="false"
          @remove="removeFilter(index)"
        />
        <ConditionRow
          v-else
          :key="`filter-${filter.attributeKey}-${index}`"
          ref="conditionsRef"
          v-model:attribute-key="filter.attributeKey"
          v-model:filter-operator="filter.filterOperator"
          v-model:query-operator="filters[index - 1].queryOperator"
          v-model:values="filter.values"
          show-query-operator
          :filter-types="attributeFilterTypes"
          @remove="removeFilter(index)"
        />
      </template>
    </ul>
    <div class="flex gap-2 justify-between">
      <Button sm ghost blue @click="addFilter">
        {{ $t('FILTER.ADD_NEW_FILTER') }}
      </Button>
      <div class="flex gap-2">
        <Button sm faded slate @click="resetFilter">
          {{ t('FILTER.CLEAR_BUTTON_LABEL') }}
        </Button>
        <Button
          v-if="isFolderView"
          sm
          solid
          blue
          :disabled="!folderNameLocal"
          @click="updateSavedCustomViews"
        >
          {{ t('FILTER.UPDATE_BUTTON_LABEL') }}
        </Button>
        <Button v-else sm solid blue @click="validateAndSubmit">
          {{ t('FILTER.SUBMIT_BUTTON_LABEL') }}
        </Button>
      </div>
    </div>
  </div>
</template>
