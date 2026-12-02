<script setup>
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';

defineProps({
  publicChannels: {
    type: Array,
    default: () => [],
  },
  privateChannels: {
    type: Array,
    default: () => [],
  },
  directMessages: {
    type: Array,
    default: () => [],
  },
  favoriteChannels: {
    type: Array,
    default: () => [],
  },
  activeChannelId: {
    type: [Number, String],
    default: null,
  },
  draftsCount: {
    type: Number,
    default: 0,
  },
  showDrafts: {
    type: Boolean,
    default: false,
  },
  searchResults: {
    type: Array,
    default: () => [],
  },
  isSearching: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits([
  'selectChannel',
  'openCreateChannel',
  'openCreateDM',
  'createCategory',
  'toggleDrafts',
  'search',
]);

const { t } = useI18n();

const searchQuery = ref('');
const showCategoryInput = ref(false);
const newCategoryName = ref('');
let searchTimer = null;

const handleSearchInput = () => {
  if (searchTimer) clearTimeout(searchTimer);
  searchTimer = setTimeout(() => {
    emit('search', searchQuery.value);
  }, 300);
};

const clearSearch = () => {
  searchQuery.value = '';
  emit('search', '');
};

const submitCategory = () => {
  const trimmed = newCategoryName.value.trim();
  if (!trimmed) return;
  emit('createCategory', trimmed);
  newCategoryName.value = '';
  showCategoryInput.value = false;
};

const getChannelIcon = channel => {
  if (channel.channel_type === 'private_channel') return 'i-lucide-lock';
  if (channel.channel_type === 'direct_message')
    return 'i-lucide-message-circle';
  return 'i-lucide-hash';
};
</script>

<template>
  <aside
    class="flex flex-col h-full w-full md:w-72 md:min-w-[18rem] md:max-w-[18rem] border-e border-n-weak bg-n-background shrink-0"
  >
    <div
      class="flex items-center justify-between px-3 h-14 border-b border-n-weak shrink-0"
    >
      <h1 class="text-sm font-semibold text-n-slate-12 truncate">
        {{ t('INTERNAL_CHAT.TITLE') }}
      </h1>
      <div class="flex items-center gap-1">
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-folder-plus"
          @click="showCategoryInput = !showCategoryInput"
        />
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-message-square-plus"
          @click="emit('openCreateDM')"
        />
        <Button
          size="xs"
          variant="ghost"
          color="slate"
          icon="i-lucide-plus"
          @click="emit('openCreateChannel')"
        />
      </div>
    </div>

    <div
      v-if="showCategoryInput"
      class="flex items-center gap-1.5 px-3 py-2 border-b border-n-weak bg-n-solid-2"
    >
      <input
        v-model="newCategoryName"
        type="text"
        class="flex-1 min-w-0 rounded-lg border border-n-weak bg-n-solid-1 px-2.5 py-1 text-xs text-n-slate-12 focus:outline-none focus:border-n-brand"
        :placeholder="t('INTERNAL_CHAT.CATEGORIES.NEW_PLACEHOLDER')"
        @keydown.enter.prevent="submitCategory"
      />
      <Button
        size="xs"
        :label="t('INTERNAL_CHAT.ACTIONS.ADD')"
        @click="submitCategory"
      />
    </div>

    <div class="p-2.5 border-b border-n-weak shrink-0">
      <div
        class="flex items-center gap-2 rounded-lg border border-n-weak bg-n-solid-1 px-2.5 py-1.5"
      >
        <Icon
          icon="i-lucide-search"
          class="size-3.5 text-n-slate-10 shrink-0"
        />
        <input
          v-model="searchQuery"
          type="text"
          class="flex-1 min-w-0 bg-transparent text-xs text-n-slate-12 placeholder:text-n-slate-10 focus:outline-none"
          :placeholder="t('INTERNAL_CHAT.SEARCH.PLACEHOLDER')"
          @input="handleSearchInput"
        />
        <button
          v-if="searchQuery"
          type="button"
          class="text-n-slate-10 hover:text-n-slate-12"
          @click="clearSearch"
        >
          <Icon icon="i-lucide-x" class="size-3.5" />
        </button>
      </div>
    </div>

    <div v-if="searchQuery.trim()" class="flex-1 overflow-y-auto p-2">
      <div v-if="isSearching" class="flex justify-center py-6">
        <Spinner class="text-n-brand" />
      </div>
      <div
        v-else-if="!searchResults.length"
        class="p-4 text-center text-xs text-n-slate-10"
      >
        {{ t('INTERNAL_CHAT.SEARCH.NO_RESULTS') }}
      </div>
      <div v-else class="flex flex-col gap-1">
        <button
          v-for="result in searchResults"
          :key="result.id"
          type="button"
          class="w-full text-start rounded-lg p-2 hover:bg-n-alpha-1 flex flex-col gap-0.5"
          @click="emit('selectChannel', result.channel_id)"
        >
          <span class="text-xs font-semibold text-n-slate-12 truncate">
            {{
              result.sender?.name || t('INTERNAL_CHAT.MESSAGES.UNKNOWN_USER')
            }}
          </span>
          <span class="text-xs text-n-slate-11 line-clamp-2 break-words">
            {{ result.content }}
          </span>
        </button>
      </div>
    </div>

    <div v-else class="flex-1 overflow-y-auto p-2 flex flex-col gap-4">
      <button
        type="button"
        class="w-full flex items-center justify-between px-2.5 py-1.5 rounded-lg text-xs font-medium transition-colors"
        :class="
          showDrafts
            ? 'bg-n-alpha-2 text-n-slate-12'
            : 'text-n-slate-11 hover:bg-n-alpha-1'
        "
        @click="emit('toggleDrafts')"
      >
        <span class="flex items-center gap-2">
          <Icon icon="i-lucide-file-edit" class="size-3.5" />
          <span>{{ t('INTERNAL_CHAT.DRAFTS.TITLE') }}</span>
        </span>
        <span
          v-if="draftsCount > 0"
          class="px-1.5 py-0.5 rounded-full bg-n-brand/15 text-n-brand text-xs font-semibold"
        >
          {{ draftsCount }}
        </span>
      </button>

      <div v-if="favoriteChannels.length" class="flex flex-col gap-0.5">
        <span
          class="px-2.5 text-xs font-semibold uppercase tracking-wide text-n-slate-10"
        >
          {{ t('INTERNAL_CHAT.SECTIONS.FAVORITES') }}
        </span>
        <button
          v-for="channel in favoriteChannels"
          :key="`fav-${channel.id}`"
          type="button"
          class="w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-lg text-sm transition-colors"
          :class="
            Number(activeChannelId) === Number(channel.id) && !showDrafts
              ? 'bg-n-alpha-2 text-n-slate-12 font-medium'
              : 'text-n-slate-11 hover:bg-n-alpha-1'
          "
          @click="emit('selectChannel', channel.id)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <Icon :icon="getChannelIcon(channel)" class="size-3.5 shrink-0" />
            <span class="truncate">{{ channel.name }}</span>
          </span>
          <span
            v-if="channel.unread_count > 0 && !channel.muted"
            class="px-1.5 py-0.5 rounded-full bg-n-brand text-white text-xs font-semibold shrink-0"
          >
            {{ channel.unread_count }}
          </span>
        </button>
      </div>

      <div class="flex flex-col gap-0.5">
        <div class="flex items-center justify-between px-2.5">
          <span
            class="text-xs font-semibold uppercase tracking-wide text-n-slate-10"
          >
            {{ t('INTERNAL_CHAT.SECTIONS.PUBLIC_CHANNELS') }}
          </span>
          <button
            type="button"
            class="text-n-slate-10 hover:text-n-slate-12"
            @click="emit('openCreateChannel')"
          >
            <Icon icon="i-lucide-plus" class="size-3.5" />
          </button>
        </div>
        <button
          v-for="channel in publicChannels"
          :key="channel.id"
          type="button"
          class="w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-lg text-sm transition-colors"
          :class="
            Number(activeChannelId) === Number(channel.id) && !showDrafts
              ? 'bg-n-alpha-2 text-n-slate-12 font-medium'
              : 'text-n-slate-11 hover:bg-n-alpha-1'
          "
          @click="emit('selectChannel', channel.id)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <Icon icon="i-lucide-hash" class="size-3.5 shrink-0" />
            <span class="truncate">{{ channel.name }}</span>
          </span>
          <span
            v-if="channel.unread_count > 0 && !channel.muted"
            class="px-1.5 py-0.5 rounded-full bg-n-brand text-white text-xs font-semibold shrink-0"
          >
            {{ channel.unread_count }}
          </span>
        </button>
      </div>

      <div class="flex flex-col gap-0.5">
        <div class="flex items-center justify-between px-2.5">
          <span
            class="text-xs font-semibold uppercase tracking-wide text-n-slate-10"
          >
            {{ t('INTERNAL_CHAT.SECTIONS.PRIVATE_CHANNELS') }}
          </span>
          <button
            type="button"
            class="text-n-slate-10 hover:text-n-slate-12"
            @click="emit('openCreateChannel')"
          >
            <Icon icon="i-lucide-plus" class="size-3.5" />
          </button>
        </div>
        <button
          v-for="channel in privateChannels"
          :key="channel.id"
          type="button"
          class="w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-lg text-sm transition-colors"
          :class="
            Number(activeChannelId) === Number(channel.id) && !showDrafts
              ? 'bg-n-alpha-2 text-n-slate-12 font-medium'
              : 'text-n-slate-11 hover:bg-n-alpha-1'
          "
          @click="emit('selectChannel', channel.id)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <Icon icon="i-lucide-lock" class="size-3.5 shrink-0" />
            <span class="truncate">{{ channel.name }}</span>
          </span>
          <span
            v-if="channel.unread_count > 0 && !channel.muted"
            class="px-1.5 py-0.5 rounded-full bg-n-brand text-white text-xs font-semibold shrink-0"
          >
            {{ channel.unread_count }}
          </span>
        </button>
      </div>

      <div class="flex flex-col gap-0.5">
        <div class="flex items-center justify-between px-2.5">
          <span
            class="text-xs font-semibold uppercase tracking-wide text-n-slate-10"
          >
            {{ t('INTERNAL_CHAT.SECTIONS.DIRECT_MESSAGES') }}
          </span>
          <button
            type="button"
            class="text-n-slate-10 hover:text-n-slate-12"
            @click="emit('openCreateDM')"
          >
            <Icon icon="i-lucide-plus" class="size-3.5" />
          </button>
        </div>
        <button
          v-for="channel in directMessages"
          :key="channel.id"
          type="button"
          class="w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-lg text-sm transition-colors"
          :class="
            Number(activeChannelId) === Number(channel.id) && !showDrafts
              ? 'bg-n-alpha-2 text-n-slate-12 font-medium'
              : 'text-n-slate-11 hover:bg-n-alpha-1'
          "
          @click="emit('selectChannel', channel.id)"
        >
          <span class="flex items-center gap-2 min-w-0">
            <Icon icon="i-lucide-message-circle" class="size-3.5 shrink-0" />
            <span class="truncate">{{ channel.name }}</span>
          </span>
          <span
            v-if="channel.unread_count > 0 && !channel.muted"
            class="px-1.5 py-0.5 rounded-full bg-n-brand text-white text-xs font-semibold shrink-0"
          >
            {{ channel.unread_count }}
          </span>
        </button>
      </div>
    </div>
  </aside>
</template>
