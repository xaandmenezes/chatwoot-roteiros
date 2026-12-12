<script setup>
import { computed, nextTick, ref } from 'vue';
import { useStore } from 'vuex';
import { useI18n } from 'vue-i18n';
import { vOnClickOutside } from '@vueuse/components';
import { useAlert } from 'dashboard/composables';
import { useDropdownPosition } from 'dashboard/composables/useDropdownPosition';
import { useKeyboardEvents } from 'dashboard/composables/useKeyboardEvents';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import {
  LEAD_TEMPERATURE_KEY,
  LEAD_TEMPERATURE_OPTIONS,
  getLeadTemperatureMeta,
} from 'dashboard/helper/leadTemperature';

const props = defineProps({
  value: {
    type: String,
    default: '',
  },
  conversationId: {
    type: [Number, String],
    default: null,
  },
  editable: {
    type: Boolean,
    default: false,
  },
  compact: {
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

const labelByValue = computed(() => ({
  morno: t('LEAD_TEMPERATURE.VALUES.MORNO'),
  quente: t('LEAD_TEMPERATURE.VALUES.QUENTE'),
  'muito quente': t('LEAD_TEMPERATURE.VALUES.MUITO_QUENTE'),
}));

const meta = computed(() => getLeadTemperatureMeta(props.value));

const sizeClass = computed(() =>
  props.compact
    ? 'h-5 px-1.5 text-[11px] leading-none gap-1'
    : 'h-6 px-2 text-xs leading-none gap-1.5'
);

const colorClass = computed(() =>
  meta.value
    ? meta.value.badgeClass
    : 'bg-n-alpha-2 text-n-slate-11 border-n-weak hover:bg-n-alpha-3'
);

const closeMenu = () => {
  isOpen.value = false;
};

const toggleMenu = async () => {
  if (isUpdating.value) return;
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

const selectTemperature = async nextValue => {
  if (isUpdating.value || !props.conversationId) {
    closeMenu();
    return;
  }
  const current = meta.value?.value || '';
  if (nextValue === current) {
    closeMenu();
    return;
  }

  isUpdating.value = true;
  try {
    await store.dispatch('updateCustomAttributes', {
      conversationId: props.conversationId,
      customAttributes: {
        [LEAD_TEMPERATURE_KEY]: nextValue,
      },
      merge: true,
    });
    if (store?.getters?.['commercialKanban/getConversations'] !== undefined) {
      store.dispatch('commercialKanban/syncConversationTemperature', {
        conversationId: props.conversationId,
        customAttributes: {
          [LEAD_TEMPERATURE_KEY]: nextValue || undefined,
        },
      });
    }
    emit('updated', nextValue);
    closeMenu();
  } catch (error) {
    useAlert(t('LEAD_TEMPERATURE.UPDATE_ERROR'));
  } finally {
    isUpdating.value = false;
  }
};
</script>

<template>
  <span v-if="editable" class="inline-flex">
    <button
      ref="triggerRef"
      type="button"
      data-testid="lead-temperature-trigger"
      :data-temperature="meta?.value || ''"
      :disabled="isUpdating"
      :aria-expanded="isOpen"
      :aria-label="t('LEAD_TEMPERATURE.LABEL')"
      class="inline-flex items-center rounded-md border font-medium whitespace-nowrap shrink-0 transition-colors cursor-pointer focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
      :class="[sizeClass, colorClass]"
      @click.stop="toggleMenu"
    >
      <Icon
        :icon="meta ? meta.icon : 'i-lucide-thermometer'"
        class="size-3 shrink-0"
      />
      <span>
        {{
          meta ? labelByValue[meta.value] : t('LEAD_TEMPERATURE.PLACEHOLDER')
        }}
      </span>
      <Icon icon="i-lucide-chevron-down" class="size-3 opacity-70 shrink-0" />
    </button>

    <Teleport v-if="isOpen" to="body">
      <div
        ref="menuRef"
        v-on-click-outside="handleClickOutside"
        :class="fixedPosition.class"
        :style="fixedPosition.style"
        class="w-48 p-1.5 flex flex-col gap-0.5 rounded-xl border border-n-strong bg-n-alpha-3 backdrop-blur-[100px] shadow-xl"
        role="listbox"
        :aria-label="t('LEAD_TEMPERATURE.LABEL')"
        @click.stop
      >
        <div
          class="px-2 py-1 text-[11px] font-medium uppercase tracking-wide text-n-slate-10"
        >
          {{ t('LEAD_TEMPERATURE.LABEL') }}
        </div>
        <button
          v-for="option in LEAD_TEMPERATURE_OPTIONS"
          :key="option.value"
          type="button"
          role="option"
          :aria-selected="meta?.value === option.value"
          :data-testid="`lead-temperature-option-${option.value}`"
          class="flex items-center justify-between w-full px-2 py-1.5 text-xs rounded-lg text-n-slate-12 hover:bg-n-alpha-2 transition-colors"
          :class="{
            'bg-n-alpha-2 font-medium': meta?.value === option.value,
          }"
          @click="selectTemperature(option.value)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <span
              class="size-2 rounded-full shrink-0"
              :class="option.dotClass"
            />
            <span class="truncate">{{ labelByValue[option.value] }}</span>
          </span>
          <Icon
            v-if="meta?.value === option.value"
            icon="i-lucide-check"
            class="size-3.5 text-n-brand shrink-0"
          />
        </button>

        <template v-if="meta">
          <div class="h-px bg-n-weak my-1" />
          <button
            type="button"
            data-testid="lead-temperature-clear"
            class="flex items-center gap-2 w-full px-2 py-1.5 text-xs rounded-lg text-n-slate-11 hover:bg-n-alpha-2 hover:text-n-ruby-11 transition-colors"
            @click="selectTemperature('')"
          >
            <Icon icon="i-lucide-x" class="size-3.5 shrink-0" />
            <span>{{ t('LEAD_TEMPERATURE.CLEAR') }}</span>
          </button>
        </template>
      </div>
    </Teleport>
  </span>

  <span
    v-else-if="meta"
    data-testid="lead-temperature-badge"
    :data-temperature="meta.value"
    class="inline-flex items-center rounded-md border font-medium whitespace-nowrap shrink-0 transition-colors"
    :class="[sizeClass, colorClass]"
  >
    <Icon :icon="meta.icon" class="size-3 shrink-0" />
    <span>{{ labelByValue[meta.value] }}</span>
  </span>
</template>
