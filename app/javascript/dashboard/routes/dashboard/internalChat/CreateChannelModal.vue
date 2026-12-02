<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
  categories: {
    type: Array,
    default: () => [],
  },
  agents: {
    type: Array,
    default: () => [],
  },
  isCreating: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'create']);

const { t } = useI18n();

const name = ref('');
const description = ref('');
const channelType = ref('public_channel');
const categoryId = ref('');
const selectedMemberIds = ref([]);

const resetForm = () => {
  name.value = '';
  description.value = '';
  channelType.value = 'public_channel';
  categoryId.value = '';
  selectedMemberIds.value = [];
};

watch(
  () => props.show,
  isOpen => {
    if (isOpen) resetForm();
  }
);

const canSubmit = computed(
  () => name.value.trim().length > 0 && !props.isCreating
);

const toggleMember = agentId => {
  const id = Number(agentId);
  if (selectedMemberIds.value.includes(id)) {
    selectedMemberIds.value = selectedMemberIds.value.filter(
      item => item !== id
    );
  } else {
    selectedMemberIds.value = [...selectedMemberIds.value, id];
  }
};

const handleSubmit = () => {
  if (!canSubmit.value) return;
  emit('create', {
    name: name.value.trim(),
    description: description.value.trim(),
    channel_type: channelType.value,
    category_id: categoryId.value ? Number(categoryId.value) : null,
    member_ids: selectedMemberIds.value,
  });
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
          {{ t('INTERNAL_CHAT.CHANNELS.CREATE_TITLE') }}
        </h3>
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-x"
          @click="emit('close')"
        />
      </div>

      <div class="grid grid-cols-2 gap-2">
        <button
          type="button"
          class="flex items-center gap-2 rounded-lg border px-3 py-2 text-sm font-medium transition-colors"
          :class="
            channelType === 'public_channel'
              ? 'border-n-brand bg-n-brand/10 text-n-brand'
              : 'border-n-weak bg-n-solid-1 text-n-slate-11'
          "
          @click="channelType = 'public_channel'"
        >
          <Icon icon="i-lucide-hash" class="size-4" />
          <span>{{ t('INTERNAL_CHAT.CHANNELS.PUBLIC') }}</span>
        </button>
        <button
          type="button"
          class="flex items-center gap-2 rounded-lg border px-3 py-2 text-sm font-medium transition-colors"
          :class="
            channelType === 'private_channel'
              ? 'border-n-brand bg-n-brand/10 text-n-brand'
              : 'border-n-weak bg-n-solid-1 text-n-slate-11'
          "
          @click="channelType = 'private_channel'"
        >
          <Icon icon="i-lucide-lock" class="size-4" />
          <span>{{ t('INTERNAL_CHAT.CHANNELS.PRIVATE') }}</span>
        </button>
      </div>

      <div class="flex flex-col gap-1.5">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.CHANNELS.NAME_LABEL') }}
        </label>
        <input
          v-model="name"
          type="text"
          class="w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand"
          :placeholder="t('INTERNAL_CHAT.CHANNELS.NAME_PLACEHOLDER')"
        />
      </div>

      <div class="flex flex-col gap-1.5">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.CHANNELS.DESCRIPTION_LABEL') }}
        </label>
        <textarea
          v-model="description"
          rows="2"
          class="w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand resize-none"
          :placeholder="t('INTERNAL_CHAT.CHANNELS.DESCRIPTION_PLACEHOLDER')"
        />
      </div>

      <div v-if="categories.length" class="flex flex-col gap-1.5">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.CHANNELS.CATEGORY_LABEL') }}
        </label>
        <select
          v-model="categoryId"
          class="w-full rounded-lg border border-n-weak bg-n-solid-1 px-3 py-2 text-sm text-n-slate-12 focus:outline-none focus:border-n-brand"
        >
          <option value="">
            {{ t('INTERNAL_CHAT.CHANNELS.NO_CATEGORY') }}
          </option>
          <option
            v-for="category in categories"
            :key="category.id"
            :value="category.id"
          >
            {{ category.name }}
          </option>
        </select>
      </div>

      <div v-if="agents.length" class="flex flex-col gap-1.5">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('INTERNAL_CHAT.CHANNELS.INITIAL_MEMBERS') }}
        </label>
        <div
          class="max-h-36 overflow-y-auto rounded-lg border border-n-weak bg-n-solid-1 p-2 flex flex-col gap-1"
        >
          <label
            v-for="agent in agents"
            :key="agent.id"
            class="flex items-center gap-2 px-2 py-1 rounded hover:bg-n-alpha-1 text-sm text-n-slate-12 cursor-pointer"
          >
            <input
              type="checkbox"
              :checked="selectedMemberIds.includes(Number(agent.id))"
              @change="toggleMember(agent.id)"
            />
            <span class="truncate">{{ agent.name }}</span>
          </label>
        </div>
      </div>

      <div class="flex items-center justify-end gap-2 pt-2">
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
          :disabled="!canSubmit"
          :label="t('INTERNAL_CHAT.CHANNELS.CREATE_BUTTON')"
          @click="handleSubmit"
        />
      </div>
    </div>
  </div>
</template>
