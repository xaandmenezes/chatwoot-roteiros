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
  <Teleport to="body">
    <div
      v-if="isOpen"
      class="fixed inset-0 z-40 flex justify-end bg-black/30 backdrop-blur-[1px] transition-opacity duration-200"
      @click.self="closeSheet"
    >
      <aside
        role="dialog"
        aria-modal="true"
        :aria-label="t('VIARI.TITLE')"
        class="flex h-full flex-col border-s border-n-weak bg-n-surface-2 shadow-2xl transition-all duration-300 ease-out"
        :class="isExpanded ? 'w-[min(94vw,1040px)]' : 'w-full max-w-[440px]'"
      >
        <SidebarActionsHeader :title="t('VIARI.TITLE')" @close="closeSheet" />
        <div class="flex min-h-0 flex-1 flex-col overflow-y-auto p-4">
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
    </div>
  </Teleport>
</template>
