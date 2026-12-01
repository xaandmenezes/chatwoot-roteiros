<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMapGetter, useStore } from 'dashboard/composables/store';
import { useAccount } from 'dashboard/composables/useAccount';
import { useUISettings } from 'dashboard/composables/useUISettings';
import SidebarActionsHeader from 'dashboard/components-next/SidebarActionsHeader.vue';
import ViariPanel from './ViariPanel.vue';

const props = defineProps({
  currentChat: {
    type: Object,
    required: true,
  },
});

const { t } = useI18n();
const store = useStore();
const { currentAccount } = useAccount();
const { uiSettings, updateUISettings } = useUISettings();

const isExpanded = ref(false);
const contactGetter = useMapGetter('contacts/getContact');
const contactId = computed(() => props.currentChat?.meta?.sender?.id);
const contact = computed(() => contactGetter.value(contactId.value) || {});
const isGroup = computed(() =>
  String(props.currentChat?.meta?.sender?.identifier || '').endsWith('@g.us')
);
const isOpen = computed(
  () =>
    Boolean(uiSettings.value?.is_viari_sidebar_open) &&
    Boolean(currentAccount.value?.viari_enabled) &&
    Boolean(props.currentChat?.id) &&
    !isGroup.value
);

const setExpanded = value => {
  isExpanded.value = Boolean(value);
};

const closeSheet = () => {
  isExpanded.value = false;
  updateUISettings({
    is_viari_sidebar_open: false,
  });
};

const handleKeydown = event => {
  if (event.key === 'Escape' && isOpen.value && !isExpanded.value) {
    closeSheet();
  }
};

watch(
  contactId,
  newId => {
    if (newId) store.dispatch('contacts/show', { id: newId });
  },
  { immediate: true }
);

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
    :aria-label="t('VIARI.TITLE')"
    class="flex h-full flex-col overflow-hidden bg-n-surface-2 fixed top-0 z-40 w-full max-w-md ltr:right-0 rtl:left-0 md:static ltr:border-l rtl:border-r border-n-weak shadow-lg md:shadow-none transition-[width] duration-200 ease-out"
    :class="
      isExpanded
        ? 'md:w-[540px] md:min-w-[500px] xl:w-[620px] 2xl:w-[680px]'
        : 'md:w-[340px] md:min-w-[340px] 2xl:w-[380px] 2xl:min-w-[380px]'
    "
  >
    <SidebarActionsHeader :title="t('VIARI.TITLE')" @close="closeSheet" />
    <div
      class="flex min-h-0 flex-1 flex-col"
      :class="isExpanded ? 'overflow-hidden p-2' : 'overflow-y-auto p-3'"
    >
      <ViariPanel
        v-if="contact?.id"
        :key="`${currentAccount.id}/${currentChat.id}/${contact.id}`"
        :conversation-id="currentChat.id"
        :contact="contact"
        inline-native
        @expand="setExpanded"
      />
    </div>
  </aside>
</template>
