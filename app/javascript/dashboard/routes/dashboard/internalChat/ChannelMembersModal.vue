<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
  channel: {
    type: Object,
    default: null,
  },
  members: {
    type: Array,
    default: () => [],
  },
  agents: {
    type: Array,
    default: () => [],
  },
  currentUserId: {
    type: Number,
    default: null,
  },
  isFetching: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'addMembers', 'removeMember']);

const { t } = useI18n();

const selectedAgentIds = ref([]);

watch(
  () => props.show,
  isOpen => {
    if (isOpen) selectedAgentIds.value = [];
  }
);

const memberIdSet = computed(
  () => new Set(props.members.map(m => Number(m.id || m.user_id)))
);

const availableAgents = computed(() =>
  props.agents.filter(agent => !memberIdSet.value.has(Number(agent.id)))
);

const toggleAgent = agentId => {
  const id = Number(agentId);
  if (selectedAgentIds.value.includes(id)) {
    selectedAgentIds.value = selectedAgentIds.value.filter(item => item !== id);
  } else {
    selectedAgentIds.value = [...selectedAgentIds.value, id];
  }
};

const handleAddMembers = () => {
  if (!selectedAgentIds.value.length) return;
  emit('addMembers', selectedAgentIds.value);
  selectedAgentIds.value = [];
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
          {{
            t('INTERNAL_CHAT.MEMBERS.TITLE', {
              name: channel?.name || '',
            })
          }}
        </h3>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-x"
          @click="emit('close')"
        />
      </div>

      <div v-if="isFetching" class="flex justify-center py-6">
        <Spinner class="text-n-brand" />
      </div>

      <div v-else class="flex flex-col gap-4">
        <div class="flex flex-col gap-1.5">
          <span class="text-xs font-medium text-n-slate-11">
            {{
              t('INTERNAL_CHAT.MEMBERS.CURRENT_COUNT', {
                count: members.length,
              })
            }}
          </span>
          <div
            class="max-h-44 overflow-y-auto rounded-lg border border-n-weak bg-n-solid-1 p-1.5 flex flex-col gap-1"
          >
            <div
              v-for="member in members"
              :key="member.id || member.user_id"
              class="flex items-center justify-between gap-2 px-2 py-1.5 rounded-lg"
            >
              <div class="flex items-center gap-2 min-w-0">
                <Avatar
                  :name="member.name || ''"
                  :src="member.thumbnail || member.avatar_url"
                  :size="24"
                  rounded-full
                />
                <span class="text-sm text-n-slate-12 truncate">
                  {{ member.name }}
                </span>
              </div>
              <Button
                v-if="
                  Number(member.id || member.user_id) !== Number(currentUserId)
                "
                size="xs"
                variant="ghost"
                color="ruby"
                :label="t('INTERNAL_CHAT.MEMBERS.REMOVE')"
                @click="emit('removeMember', member.id || member.user_id)"
              />
            </div>
          </div>
        </div>

        <div v-if="availableAgents.length" class="flex flex-col gap-1.5">
          <span class="text-xs font-medium text-n-slate-11">
            {{ t('INTERNAL_CHAT.MEMBERS.ADD_MEMBERS') }}
          </span>
          <div
            class="max-h-36 overflow-y-auto rounded-lg border border-n-weak bg-n-solid-1 p-1.5 flex flex-col gap-1"
          >
            <label
              v-for="agent in availableAgents"
              :key="agent.id"
              class="flex items-center gap-2 px-2 py-1.5 rounded-lg hover:bg-n-alpha-1 cursor-pointer"
            >
              <input
                type="checkbox"
                :checked="selectedAgentIds.includes(Number(agent.id))"
                @change="toggleAgent(agent.id)"
              />
              <span class="text-sm text-n-slate-12 truncate">
                {{ agent.name }}
              </span>
            </label>
          </div>
          <Button
            size="sm"
            class="self-end mt-1"
            :disabled="!selectedAgentIds.length"
            :label="t('INTERNAL_CHAT.MEMBERS.ADD_BUTTON')"
            @click="handleAddMembers"
          />
        </div>
      </div>
    </div>
  </div>
</template>
