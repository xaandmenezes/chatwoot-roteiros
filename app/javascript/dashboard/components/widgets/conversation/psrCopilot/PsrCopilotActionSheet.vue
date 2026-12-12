<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAccount } from 'dashboard/composables/useAccount';
import { useUISettings } from 'dashboard/composables/useUISettings';
import SidebarActionsHeader from 'dashboard/components-next/SidebarActionsHeader.vue';
import PsrCopilotPanel from './PsrCopilotPanel.vue';

const props = defineProps({
  currentChat: {
    type: Object,
    required: true,
  },
});

const { t } = useI18n();
const { currentAccount } = useAccount();
const { uiSettings, updateUISettings } = useUISettings();

const isExpanded = ref(false);
const contactId = computed(() => props.currentChat?.meta?.sender?.id || null);

const isOpen = computed(
  () =>
    Boolean(uiSettings.value?.is_psr_copilot_sidebar_open) &&
    Boolean(currentAccount.value?.psr_ai_copilot_enabled) &&
    Boolean(props.currentChat?.id)
);

const headerButtons = computed(() => [
  {
    key: 'toggle_expand',
    icon: isExpanded.value ? 'i-lucide-minimize-2' : 'i-lucide-maximize-2',
    tooltip: isExpanded.value
      ? t('PSR_COPILOT.COLLAPSE')
      : t('PSR_COPILOT.EXPAND'),
  },
]);

const handleHeaderAction = key => {
  if (key === 'toggle_expand') {
    isExpanded.value = !isExpanded.value;
  }
};

const closeSheet = () => {
  isExpanded.value = false;
  updateUISettings({
    is_psr_copilot_sidebar_open: false,
  });
};

const OPEN_DIALOG_SELECTOR = 'dialog[open], [role="dialog"][aria-modal="true"]';

const hasOpenModalDialog = () =>
  Boolean(document.querySelector(OPEN_DIALOG_SELECTOR));

const handleKeydown = event => {
  if (
    event.key !== 'Escape' ||
    event.defaultPrevented ||
    !isOpen.value ||
    hasOpenModalDialog()
  ) {
    return;
  }
  closeSheet();
};

watch(
  () => props.currentChat?.id,
  () => {
    isExpanded.value = false;
  }
);

onMounted(() => window.addEventListener('keydown', handleKeydown));
onBeforeUnmount(() => window.removeEventListener('keydown', handleKeydown));
</script>

<template>
  <aside
    v-if="isOpen"
    data-testid="psr-copilot-sidebar"
    :aria-label="t('PSR_COPILOT.TITLE')"
    class="flex h-full flex-col overflow-hidden bg-n-surface-2 fixed top-0 z-40 w-full max-w-md end-0 md:static border-s border-n-weak shadow-lg md:shadow-none transition-[width] duration-200 ease-out"
    :class="
      isExpanded
        ? 'md:w-[32.5rem] md:min-w-[29rem] xl:w-[37.5rem] 2xl:w-[41rem]'
        : 'md:w-[22.5rem] md:min-w-[21rem] 2xl:w-[25rem] 2xl:min-w-[23.5rem]'
    "
  >
    <SidebarActionsHeader
      :title="t('PSR_COPILOT.TITLE')"
      :buttons="headerButtons"
      @click="handleHeaderAction"
      @close="closeSheet"
    />

    <PsrCopilotPanel
      :key="`${currentAccount.id}/${currentChat.id}`"
      :conversation-id="currentChat.id"
      :contact-id="contactId"
    />
  </aside>
  <template v-else />
</template>
