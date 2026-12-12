<script setup>
import { computed, nextTick, onMounted, ref, watch } from 'vue';
import { useStore } from 'vuex';
import { useI18n } from 'vue-i18n';
import { vOnClickOutside } from '@vueuse/components';
import { useAlert } from 'dashboard/composables';
import { useDropdownPosition } from 'dashboard/composables/useDropdownPosition';
import { useKeyboardEvents } from 'dashboard/composables/useKeyboardEvents';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  stageId: {
    type: [Number, String],
    default: null,
  },
  disabled: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['updated']);

const store = useStore();
const { t } = useI18n();
const isUpdating = ref(false);
const isOpen = ref(false);
const triggerRef = ref(null);
const menuRef = ref(null);

const { fixedPosition, updatePosition } = useDropdownPosition(
  triggerRef,
  menuRef,
  isOpen,
  { align: 'end' }
);

const accountId = computed(() => store?.getters?.getCurrentAccountId);
const stages = computed(
  () => store?.getters?.['commercialKanban/getStages'] || []
);
const activeStages = computed(() =>
  stages.value
    .filter(stage => stage.active !== false)
    .sort((a, b) => (a.position ?? 0) - (b.position ?? 0))
);

const currentStage = computed(() => {
  if (props.stageId === null || props.stageId === undefined) return null;
  return (
    activeStages.value.find(
      stage => Number(stage.id) === Number(props.stageId)
    ) || null
  );
});

const loadStages = () => {
  if (typeof store?.dispatch !== 'function') return;
  store.dispatch('commercialKanban/fetchStages').catch(() => {});
};

onMounted(loadStages);
watch(accountId, (nextAccountId, prevAccountId) => {
  if (nextAccountId && nextAccountId !== prevAccountId) {
    loadStages();
  }
});

const closeMenu = () => {
  isOpen.value = false;
};

const toggleMenu = async () => {
  if (props.disabled || isUpdating.value) return;
  isOpen.value = !isOpen.value;
  if (isOpen.value) {
    await nextTick();
    updatePosition();
  }
};

const handleClickOutside = event => {
  if (triggerRef.value?.contains(event.target)) return;
  closeMenu();
};

useKeyboardEvents({
  Escape: {
    action: () => {
      if (isOpen.value) closeMenu();
    },
    allowOnFocusedInput: true,
  },
});

const selectStage = async nextStageId => {
  const currentId = currentStage.value?.id ?? null;
  const normalizedNext =
    nextStageId === null || nextStageId === undefined
      ? null
      : Number(nextStageId);

  if (isUpdating.value || normalizedNext === currentId) {
    closeMenu();
    return;
  }

  isUpdating.value = true;
  try {
    await store.dispatch('commercialKanban/updateConversationStage', {
      conversationId: props.conversationId,
      stageId: normalizedNext,
    });
    emit('updated', normalizedNext);
    closeMenu();
  } catch (error) {
    useAlert(t('COMMERCIAL_KANBAN.STAGE_UPDATE_ERROR'));
  } finally {
    isUpdating.value = false;
  }
};
</script>

<template>
  <span class="inline-flex">
    <button
      ref="triggerRef"
      type="button"
      data-testid="funnel-stage-selector-trigger"
      :disabled="disabled || isUpdating"
      :aria-expanded="isOpen"
      :aria-label="t('COMMERCIAL_KANBAN.STAGE_SELECTOR_LABEL')"
      class="inline-flex items-center gap-1.5 h-6 px-2 rounded-md border border-n-weak bg-n-alpha-2 hover:bg-n-alpha-3 text-xs font-medium text-n-slate-12 whitespace-nowrap max-w-[170px] transition-colors cursor-pointer disabled:opacity-60 disabled:cursor-not-allowed focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
      @click.stop="toggleMenu"
    >
      <span
        class="size-2 rounded-full shrink-0"
        :class="{ 'bg-n-slate-7': !currentStage?.color }"
        :style="
          currentStage?.color
            ? { backgroundColor: currentStage.color }
            : undefined
        "
      />
      <span class="truncate">
        {{ currentStage ? currentStage.name : t('COMMERCIAL_KANBAN.NO_STAGE') }}
      </span>
      <Icon icon="i-lucide-chevron-down" class="size-3 opacity-70 shrink-0" />
    </button>

    <Teleport v-if="isOpen" to="body">
      <div
        ref="menuRef"
        v-on-click-outside="handleClickOutside"
        :class="fixedPosition.class"
        :style="fixedPosition.style"
        class="w-56 p-1.5 flex flex-col gap-0.5 rounded-xl border border-n-strong bg-n-alpha-3 backdrop-blur-[100px] shadow-xl"
        role="listbox"
        :aria-label="t('COMMERCIAL_KANBAN.STAGE_SELECTOR_LABEL')"
        @click.stop
      >
        <div
          class="px-2 py-1 text-[11px] font-medium uppercase tracking-wide text-n-slate-10"
        >
          {{ t('COMMERCIAL_KANBAN.STAGE_SELECTOR_LABEL') }}
        </div>
        <button
          v-for="stage in activeStages"
          :key="stage.id"
          type="button"
          role="option"
          :aria-selected="currentStage?.id === stage.id"
          :data-testid="`funnel-stage-option-${stage.id}`"
          class="flex items-center justify-between w-full px-2 py-1.5 text-xs rounded-lg text-n-slate-12 hover:bg-n-alpha-2 transition-colors"
          :class="{
            'bg-n-alpha-2 font-medium': currentStage?.id === stage.id,
          }"
          @click="selectStage(stage.id)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <span
              class="size-2 rounded-full shrink-0"
              :style="{ backgroundColor: stage.color || '#64748B' }"
            />
            <span class="truncate">{{ stage.name }}</span>
          </span>
          <Icon
            v-if="currentStage?.id === stage.id"
            icon="i-lucide-check"
            class="size-3.5 text-n-brand shrink-0"
          />
        </button>

        <div v-if="activeStages.length" class="h-px bg-n-weak my-1" />

        <button
          type="button"
          role="option"
          :aria-selected="!currentStage"
          data-testid="funnel-stage-option-none"
          class="flex items-center justify-between w-full px-2 py-1.5 text-xs rounded-lg text-n-slate-11 hover:bg-n-alpha-2 transition-colors"
          :class="{
            'bg-n-alpha-2 font-medium text-n-slate-12': !currentStage,
          }"
          @click="selectStage(null)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <span class="size-2 rounded-full bg-n-slate-7 shrink-0" />
            <span class="truncate">{{ t('COMMERCIAL_KANBAN.NO_STAGE') }}</span>
          </span>
          <Icon
            v-if="!currentStage"
            icon="i-lucide-check"
            class="size-3.5 text-n-brand shrink-0"
          />
        </button>
      </div>
    </Teleport>
  </span>
</template>
