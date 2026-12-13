<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useStore } from 'vuex';
import { useRoute } from 'vue-router';
import { useI18n } from 'vue-i18n';
import Draggable from 'vuedraggable';
import { useAlert } from 'dashboard/composables';
import { LEAD_TEMPERATURE_OPTIONS } from 'dashboard/helper/leadTemperature';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import CommercialKanbanCard from './CommercialKanbanCard.vue';
import CommercialStagesManagerModal from './CommercialStagesManagerModal.vue';

const store = useStore();
const route = useRoute();
const { t } = useI18n();

const showStagesModal = ref(false);
const loadError = ref('');
const searchInput = ref('');
const movingIds = ref({});
const columnCards = ref({});
let searchDebounceTimer = null;

const accountId = computed(
  () => store.getters.getCurrentAccountId || route.params.accountId
);
const currentUserId = computed(
  () =>
    store.getters.getCurrentUserID || store.getters.getCurrentUser?.id || null
);
const defaultAssigneeId = computed(() =>
  currentUserId.value ? String(currentUserId.value) : ''
);

const stages = computed(
  () => store.getters['commercialKanban/getStages'] || []
);
const activeStages = computed(
  () => store.getters['commercialKanban/getActiveStages'] || []
);
const conversations = computed(
  () => store.getters['commercialKanban/getConversations'] || []
);
const meta = computed(() => store.getters['commercialKanban/getMeta'] || {});
const filters = computed(
  () => store.getters['commercialKanban/getFilters'] || {}
);
const uiFlags = computed(
  () => store.getters['commercialKanban/getUIFlags'] || {}
);

const inactiveStagesMap = computed(() => {
  const map = new Map();
  stages.value.forEach(stage => {
    if (stage.active === false) {
      map.set(Number(stage.id), stage);
    }
  });
  return map;
});

const activeStageIds = computed(
  () => new Set(activeStages.value.map(stage => Number(stage.id)))
);

const unassignedConversations = computed(() =>
  conversations.value.filter(conv => {
    const stageId = conv.psr_funnel_stage_id;
    if (stageId === null || stageId === undefined || stageId === '') {
      return true;
    }
    return !activeStageIds.value.has(Number(stageId));
  })
);

const showUnassignedColumn = computed(
  () =>
    unassignedConversations.value.length > 0 || activeStages.value.length === 0
);

const columns = computed(() => {
  const cols = [];
  if (showUnassignedColumn.value) {
    cols.push({
      key: 'unassigned',
      stageId: null,
      name: t('COMMERCIAL_KANBAN.NO_STAGE'),
      color: '#64748B',
      isUnassigned: true,
    });
  }
  activeStages.value.forEach(stage => {
    cols.push({
      key: String(stage.id),
      stageId: stage.id,
      name: stage.name,
      color: stage.color || '#3B82F6',
      isUnassigned: false,
    });
  });
  return cols;
});

const rebuildColumnLists = () => {
  const next = { unassigned: [] };
  activeStages.value.forEach(stage => {
    next[String(stage.id)] = [];
  });

  conversations.value.forEach(conv => {
    const rawStageId = conv.psr_funnel_stage_id;
    if (
      rawStageId !== null &&
      rawStageId !== undefined &&
      rawStageId !== '' &&
      activeStageIds.value.has(Number(rawStageId))
    ) {
      next[String(Number(rawStageId))].push(conv);
    } else {
      next.unassigned.push(conv);
    }
  });

  columnCards.value = next;
};

watch([conversations, activeStages], rebuildColumnLists, {
  immediate: true,
  deep: true,
});

const temperatureLabelMap = computed(() => ({
  morno: t('LEAD_TEMPERATURE.VALUES.MORNO'),
  quente: t('LEAD_TEMPERATURE.VALUES.QUENTE'),
  'muito quente': t('LEAD_TEMPERATURE.VALUES.MUITO_QUENTE'),
}));

const statusOptions = computed(() => [
  { value: 'open', label: t('COMMERCIAL_KANBAN.FILTERS.STATUS_OPEN') },
  { value: 'pending', label: t('COMMERCIAL_KANBAN.FILTERS.STATUS_PENDING') },
  { value: 'snoozed', label: t('COMMERCIAL_KANBAN.FILTERS.STATUS_SNOOZED') },
  { value: 'resolved', label: t('COMMERCIAL_KANBAN.FILTERS.STATUS_RESOLVED') },
  { value: 'all', label: t('COMMERCIAL_KANBAN.FILTERS.STATUS_ALL') },
]);

const hasActiveFilters = computed(
  () =>
    (filters.value.status && filters.value.status !== 'open') ||
    Boolean(filters.value.temperature) ||
    (filters.value.assigneeId || '') !== defaultAssigneeId.value ||
    Boolean(filters.value.inboxId) ||
    Boolean(filters.value.teamId) ||
    Boolean(filters.value.q)
);

const loadBoard = async (overrideFilters = {}) => {
  loadError.value = '';
  try {
    await store.dispatch('commercialKanban/fetchBoard', overrideFilters);
  } catch (error) {
    loadError.value = t('COMMERCIAL_KANBAN.LOAD_ERROR');
    useAlert(t('COMMERCIAL_KANBAN.LOAD_ERROR'));
  }
};

const applyFilter = patch => {
  loadBoard(patch);
};

const handleSearchInput = value => {
  searchInput.value = value;
  if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
  searchDebounceTimer = setTimeout(() => {
    loadBoard({ q: searchInput.value });
  }, 300);
};

const flushSearch = () => {
  if (searchDebounceTimer) {
    clearTimeout(searchDebounceTimer);
    searchDebounceTimer = null;
  }
  loadBoard({ q: searchInput.value });
};

const clearAllFilters = async () => {
  if (searchDebounceTimer) {
    clearTimeout(searchDebounceTimer);
    searchDebounceTimer = null;
  }
  searchInput.value = '';
  await store.dispatch('commercialKanban/resetFilters');
  await loadBoard(
    defaultAssigneeId.value ? { assigneeId: defaultAssigneeId.value } : {}
  );
};

const getInactiveStageForConversation = conv => {
  if (
    conv.psr_funnel_stage_id === null ||
    conv.psr_funnel_stage_id === undefined
  ) {
    return null;
  }
  return inactiveStagesMap.value.get(Number(conv.psr_funnel_stage_id)) || null;
};

const canMoveCard = event => {
  const draggedId = event?.draggedContext?.element?.id;
  if (!draggedId) return true;
  return !movingIds.value[Number(draggedId)];
};

const moveConversationToStage = async (conversationId, stageId) => {
  const numericId = Number(conversationId);
  if (movingIds.value[numericId]) {
    rebuildColumnLists();
    return;
  }

  const currentConv = conversations.value.find(c => c.id === numericId);
  const currentStageId =
    currentConv?.psr_funnel_stage_id === undefined
      ? null
      : currentConv.psr_funnel_stage_id;
  const normalizedCurrent =
    currentStageId === null || currentStageId === ''
      ? null
      : Number(currentStageId);
  const normalizedTarget =
    stageId === null || stageId === undefined || stageId === ''
      ? null
      : Number(stageId);

  if (normalizedCurrent === normalizedTarget) return;

  movingIds.value = { ...movingIds.value, [numericId]: true };
  try {
    await store.dispatch('commercialKanban/updateConversationStage', {
      conversationId: numericId,
      stageId: normalizedTarget,
    });
  } catch (error) {
    rebuildColumnLists();
    useAlert(t('COMMERCIAL_KANBAN.STAGE_UPDATE_ERROR'));
  } finally {
    const nextMoving = { ...movingIds.value };
    delete nextMoving[numericId];
    movingIds.value = nextMoving;
  }
};

const handleDragChange = (targetStageId, event) => {
  if (!event?.added?.element) return;
  moveConversationToStage(event.added.element.id, targetStageId);
};

const handleStagesUpdated = () => {
  rebuildColumnLists();
};

onMounted(() => {
  searchInput.value = filters.value.q || '';
  if (!filters.value.assigneeId && defaultAssigneeId.value) {
    loadBoard({ assigneeId: defaultAssigneeId.value });
  } else {
    loadBoard();
  }
});

watch(accountId, (nextAccountId, prevAccountId) => {
  if (nextAccountId && nextAccountId !== prevAccountId) {
    loadBoard();
  }
});

onBeforeUnmount(() => {
  if (searchDebounceTimer) {
    clearTimeout(searchDebounceTimer);
  }
});
</script>

<template>
  <div
    data-testid="commercial-kanban-board"
    class="flex flex-col w-full h-full overflow-hidden bg-n-surface-1 px-4 pt-4 pb-3 gap-3"
  >
    <!-- Header -->
    <header class="shrink-0 flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-col gap-0.5 min-w-0">
        <div class="flex items-center gap-2.5">
          <h1 class="m-0 text-lg font-semibold text-n-slate-12 truncate">
            {{ t('COMMERCIAL_KANBAN.TITLE') }}
          </h1>
          <span
            data-testid="kanban-total-leads"
            class="px-2 py-0.5 rounded-full text-xs font-medium bg-n-alpha-2 text-n-slate-11 whitespace-nowrap"
          >
            {{
              t(
                'COMMERCIAL_KANBAN.TOTAL_LEADS',
                { count: conversations.length },
                conversations.length
              )
            }}
          </span>
        </div>
        <p class="m-0 text-xs text-n-slate-10 truncate">
          {{ t('COMMERCIAL_KANBAN.SUBTITLE') }}
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2 shrink-0">
        <Button
          variant="faded"
          color="slate"
          size="sm"
          icon="i-lucide-sliders-horizontal"
          data-testid="manage-stages-btn"
          :label="t('COMMERCIAL_KANBAN.MANAGE_STAGES')"
          @click="showStagesModal = true"
        />
        <Button
          variant="faded"
          color="slate"
          size="sm"
          icon="i-lucide-refresh-cw"
          data-testid="refresh-board-btn"
          :is-loading="uiFlags.isFetching"
          :label="t('COMMERCIAL_KANBAN.REFRESH')"
          @click="loadBoard()"
        />
      </div>
    </header>

    <!-- Filters Bar -->
    <section class="shrink-0 flex flex-col gap-2">
      <div class="flex flex-wrap items-center gap-2">
        <!-- Search -->
        <div class="relative flex-1 min-w-[220px] max-w-sm">
          <Icon
            icon="i-lucide-search"
            class="size-3.5 text-n-slate-10 absolute left-2.5 top-1/2 -translate-y-1/2 pointer-events-none"
          />
          <input
            :value="searchInput"
            type="text"
            data-testid="kanban-search-input"
            :placeholder="t('COMMERCIAL_KANBAN.SEARCH_PLACEHOLDER')"
            class="!m-0 !h-8 !py-0 !pl-8 !pr-3 w-full rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12 focus:outline-none focus:border-n-brand"
            @input="handleSearchInput($event.target.value)"
            @keyup.enter="flushSearch"
          />
        </div>

        <!-- Temperature Pills -->
        <div
          class="flex flex-wrap items-center gap-1.5"
          role="group"
          :aria-label="t('COMMERCIAL_KANBAN.FILTERS.TEMPERATURE')"
        >
          <button
            type="button"
            data-testid="temp-filter-all"
            class="h-8 px-2.5 rounded-lg border text-xs font-medium transition-colors"
            :class="
              !filters.temperature
                ? 'border-n-brand bg-n-brand text-white'
                : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
            "
            @click="applyFilter({ temperature: '' })"
          >
            {{ t('LEAD_TEMPERATURE.ALL') }}
          </button>
          <button
            v-for="option in LEAD_TEMPERATURE_OPTIONS"
            :key="option.value"
            type="button"
            :data-testid="`temp-filter-${option.value}`"
            class="inline-flex items-center gap-1.5 h-8 px-2.5 rounded-lg border text-xs font-medium transition-colors"
            :class="
              filters.temperature === option.value
                ? 'border-n-brand bg-n-brand text-white'
                : 'border-n-weak bg-n-solid-2 text-n-slate-12 hover:bg-n-alpha-2'
            "
            @click="applyFilter({ temperature: option.value })"
          >
            <span
              class="size-2 rounded-full shrink-0"
              :class="option.dotClass"
            />
            <span>{{ temperatureLabelMap[option.value] }}</span>
          </button>
        </div>

        <!-- Status / Team / Assignee / Inbox Selects -->
        <div class="flex flex-wrap items-center gap-2">
          <select
            :value="filters.status || 'open'"
            data-testid="status-filter-select"
            :aria-label="t('COMMERCIAL_KANBAN.FILTERS.STATUS')"
            class="!m-0 !h-8 !w-auto !py-0 !pl-2.5 !pr-7 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12"
            @change="applyFilter({ status: $event.target.value })"
          >
            <option
              v-for="statusOpt in statusOptions"
              :key="statusOpt.value"
              :value="statusOpt.value"
            >
              {{ statusOpt.label }}
            </option>
          </select>

          <select
            :value="filters.teamId || ''"
            data-testid="team-filter-select"
            :aria-label="t('COMMERCIAL_KANBAN.FILTERS.TEAM')"
            class="!m-0 !h-8 !w-auto !py-0 !pl-2.5 !pr-7 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12"
            @change="applyFilter({ teamId: $event.target.value })"
          >
            <option value="">
              {{ t('COMMERCIAL_KANBAN.FILTERS.ALL_TEAMS') }}
            </option>
            <option
              v-for="team in meta.teams || []"
              :key="team.id"
              :value="String(team.id)"
            >
              {{ team.name }}
            </option>
          </select>

          <select
            :value="filters.assigneeId || ''"
            data-testid="assignee-filter-select"
            :aria-label="t('COMMERCIAL_KANBAN.FILTERS.ASSIGNEE')"
            class="!m-0 !h-8 !w-auto !py-0 !pl-2.5 !pr-7 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12"
            @change="applyFilter({ assigneeId: $event.target.value })"
          >
            <option value="">
              {{ t('COMMERCIAL_KANBAN.FILTERS.ALL_ASSIGNEES') }}
            </option>
            <option value="unassigned">
              {{ t('COMMERCIAL_KANBAN.FILTERS.UNASSIGNED') }}
            </option>
            <option
              v-for="agent in meta.agents || []"
              :key="agent.id"
              :value="String(agent.id)"
            >
              {{ agent.available_name || agent.name }}
            </option>
          </select>

          <select
            v-if="meta.inboxes?.length"
            :value="filters.inboxId || ''"
            data-testid="inbox-filter-select"
            :aria-label="t('COMMERCIAL_KANBAN.FILTERS.INBOX')"
            class="!m-0 !h-8 !w-auto !py-0 !pl-2.5 !pr-7 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12"
            @change="applyFilter({ inboxId: $event.target.value })"
          >
            <option value="">
              {{ t('COMMERCIAL_KANBAN.FILTERS.ALL_INBOXES') }}
            </option>
            <option
              v-for="inbox in meta.inboxes"
              :key="inbox.id"
              :value="String(inbox.id)"
            >
              {{ inbox.name }}
            </option>
          </select>

          <Button
            v-if="hasActiveFilters"
            variant="ghost"
            color="slate"
            size="xs"
            icon="i-lucide-x"
            data-testid="clear-filters-btn"
            :label="t('COMMERCIAL_KANBAN.FILTERS.CLEAR_FILTERS')"
            @click="clearAllFilters"
          />
        </div>
      </div>
    </section>

    <!-- Error Banner -->
    <div
      v-if="loadError"
      data-testid="kanban-load-error"
      class="shrink-0 rounded-xl border border-n-ruby-6 bg-n-ruby-3 px-3.5 py-2.5 text-xs font-medium text-n-ruby-11"
    >
      {{ loadError }}
    </div>

    <!-- Loading state (initial load) -->
    <div
      v-if="uiFlags.isFetching && !stages.length"
      data-testid="kanban-loading"
      class="flex-1 flex items-center justify-center text-sm text-n-slate-11"
    >
      <Icon icon="i-lucide-loader-2" class="size-5 animate-spin mr-2" />
      <span>{{ t('COMMERCIAL_KANBAN.TITLE') }}</span>
    </div>

    <!-- Columns -->
    <div
      v-else
      class="flex-1 min-h-0 flex gap-3 overflow-x-auto pb-2 items-stretch"
    >
      <section
        v-for="column in columns"
        :key="column.key"
        :data-testid="`kanban-column-${column.key}`"
        class="h-full min-h-0 min-w-[290px] w-[320px] shrink-0 rounded-xl border border-n-weak bg-n-solid-2 flex flex-col overflow-hidden"
      >
        <div
          class="h-1 w-full shrink-0"
          :style="{ backgroundColor: column.color }"
        />
        <div
          class="px-3.5 py-2.5 border-b border-n-weak flex items-center justify-between gap-2 shrink-0"
        >
          <div class="flex items-center gap-2 min-w-0">
            <span
              class="size-2.5 rounded-full shrink-0"
              :style="{ backgroundColor: column.color }"
            />
            <h2 class="m-0 text-sm font-semibold text-n-slate-12 truncate">
              {{ column.name }}
            </h2>
          </div>
          <span
            :data-testid="`column-count-${column.key}`"
            class="px-2 py-0.5 rounded-full text-xs font-semibold bg-n-alpha-2 text-n-slate-12 tabular-nums shrink-0"
          >
            {{ (columnCards[column.key] || []).length }}
          </span>
        </div>

        <Draggable
          :list="columnCards[column.key]"
          item-key="id"
          group="commercial-kanban-cards"
          ghost-class="opacity-50"
          :animation="150"
          :move="canMoveCard"
          class="flex-1 min-h-[120px] flex flex-col gap-2.5 overflow-y-auto p-2.5"
          @change="event => handleDragChange(column.stageId, event)"
        >
          <template #item="{ element }">
            <CommercialKanbanCard
              :conversation="element"
              :account-id="accountId"
              :active-stages="activeStages"
              :inactive-stage="
                column.isUnassigned
                  ? getInactiveStageForConversation(element)
                  : null
              "
              :is-moving="Boolean(movingIds[element.id])"
              @move-stage="
                ({ conversationId, stageId }) =>
                  moveConversationToStage(conversationId, stageId)
              "
            />
          </template>
          <template #footer>
            <div
              v-if="!(columnCards[column.key] || []).length"
              :data-testid="`empty-column-${column.key}`"
              class="py-8 px-3 text-center text-xs text-n-slate-10 border border-dashed border-n-weak rounded-lg"
            >
              {{ t('COMMERCIAL_KANBAN.EMPTY_COLUMN') }}
            </div>
          </template>
        </Draggable>
      </section>
    </div>

    <!-- Stage Management Modal -->
    <CommercialStagesManagerModal
      :show="showStagesModal"
      :stages="stages"
      :is-saving="Boolean(uiFlags.isSavingStage)"
      @close="showStagesModal = false"
      @updated="handleStagesUpdated"
    />
  </div>
</template>
