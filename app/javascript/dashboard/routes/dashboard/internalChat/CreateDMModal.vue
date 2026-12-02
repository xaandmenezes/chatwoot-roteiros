<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
  agents: {
    type: Array,
    default: () => [],
  },
  currentUserId: {
    type: Number,
    default: null,
  },
  isCreating: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'create']);

const { t } = useI18n();

const searchQuery = ref('');
const selectedUserIds = ref([]);

watch(
  () => props.show,
  isOpen => {
    if (isOpen) {
      searchQuery.value = '';
      selectedUserIds.value = [];
    }
  }
);

const filteredAgents = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  return props.agents.filter(agent => {
    if (Number(agent.id) === Number(props.currentUserId)) return false;
    if (!q) return true;
    return (
      agent.name?.toLowerCase().includes(q) ||
      agent.email?.toLowerCase().includes(q)
    );
  });
});

const toggleUser = userId => {
  const id = Number(userId);
  if (selectedUserIds.value.includes(id)) {
    selectedUserIds.value = selectedUserIds.value.filter(item => item !== id);
  } else {
    selectedUserIds.value = [...selectedUserIds.value, id];
  }
};

const handleSubmit = () => {
  if (!selectedUserIds.value.length || props.isCreating) return;
  emit('create', selectedUserIds.value);
};
</script>

<template>
  <div
    v-if="show"
    class="fixed inset-0 z-50 flex items-center justify-center bg-n-alpha-black1 p-4"
    @click.self="emit('close')"
  >
    <div
      class="w-full max-w-md rounded-xl border border-n-weak bg-n-solid-2 p-5 shadow-xl flex flex-col gap-4"
    >
      <div class="flex items-center justify-between">
        <h3 class="text-base font-semibold text-n-slate-12">
          {{ t('INTERNAL_CHAT.DM.CREATE_TITLE') }}
        </h3>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-x"
          @click="emit('close')"
        />
      </div>

      <input
        v-model="searchQuery"
        type="text"
        class="w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand"
        :placeholder="t('INTERNAL_CHAT.DM.SEARCH_AGENTS')"
      />

      <div
        class="max-h-60 overflow-y-auto rounded-lg border border-n-weak bg-n-solid-1 p-1.5 flex flex-col gap-1"
      >
        <label
          v-for="agent in filteredAgents"
          :key="agent.id"
          class="flex items-center gap-2.5 px-2.5 py-2 rounded-lg hover:bg-n-alpha-1 cursor-pointer"
        >
          <input
            type="checkbox"
            :checked="selectedUserIds.includes(Number(agent.id))"
            @change="toggleUser(agent.id)"
          />
          <Avatar
            :name="agent.name"
            :src="agent.thumbnail || agent.avatar_url"
            :size="24"
            rounded-full
          />
          <div class="min-w-0 flex flex-col">
            <span class="text-sm font-medium text-n-slate-12 truncate">
              {{ agent.name }}
            </span>
            <span class="text-xs text-n-slate-10 truncate">
              {{ agent.email }}
            </span>
          </div>
        </label>
        <p
          v-if="!filteredAgents.length"
          class="p-4 text-center text-xs text-n-slate-10"
        >
          {{ t('INTERNAL_CHAT.DM.NO_AGENTS_FOUND') }}
        </p>
      </div>

      <div class="flex items-center justify-end gap-2 pt-1">
        <Button
          size="sm"
          variant="faded"
          color="slate"
          :label="t('INTERNAL_CHAT.ACTIONS.CANCEL')"
          @click="emit('close')"
        />
        <Button
          size="sm"
          :is-loading="isCreating"
          :disabled="!selectedUserIds.length || isCreating"
          :label="t('INTERNAL_CHAT.DM.START_BUTTON')"
          @click="handleSubmit"
        />
      </div>
    </div>
  </div>
</template>
