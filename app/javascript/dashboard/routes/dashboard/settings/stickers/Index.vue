<script setup>
import { computed, onBeforeUnmount, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { formatBytes } from 'shared/helpers/FileHelper';
import StickersAPI from 'dashboard/api/stickers';
import { formatUpdatedAt } from './helpers';

import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import StickerFormDialog from './StickerFormDialog.vue';

import Button from 'dashboard/components-next/button/Button.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';

defineOptions({
  name: 'StickersSettings',
});

const { t } = useI18n();

const records = ref([]);
const isLoading = ref(true);
const fetchError = ref(false);
const searchQuery = ref('');
const statusFilter = ref('active');
const actionLoadingId = ref(null);

const isFormOpen = ref(false);
const editingSticker = ref(null);

const packForm = reactive({
  packName: '',
  packPublisher: '',
});
const isSettingsDirty = ref(false);
const isSavingSettings = ref(false);

let fetchRequestId = 0;
let searchTimer = null;

const clearSearchTimer = () => {
  if (!searchTimer) return;
  clearTimeout(searchTimer);
  searchTimer = null;
};

const tabs = computed(() => [
  { key: 'active', label: t('STICKERS.TABS.ACTIVE') },
  { key: 'archived', label: t('STICKERS.TABS.ARCHIVED') },
  { key: 'all', label: t('STICKERS.TABS.ALL') },
]);

const activeTabIndex = computed(() =>
  tabs.value.findIndex(tab => tab.key === statusFilter.value)
);

const emptyMessage = computed(() => {
  if (searchQuery.value.trim()) return t('STICKERS.LIST.NO_RESULTS');
  if (statusFilter.value === 'archived') return t('STICKERS.LIST.404_ARCHIVED');
  if (statusFilter.value === 'all') return t('STICKERS.LIST.404_ALL');
  return t('STICKERS.LIST.404');
});

const fetchStickers = async () => {
  fetchRequestId += 1;
  const requestId = fetchRequestId;
  isLoading.value = true;
  fetchError.value = false;

  try {
    const { data } = await StickersAPI.get({
      status: statusFilter.value,
      query: searchQuery.value.trim() || undefined,
    });
    if (requestId !== fetchRequestId) return;
    records.value = data?.payload || [];
    if (!isSettingsDirty.value && data?.meta) {
      packForm.packName = data.meta.pack_name || '';
      packForm.packPublisher = data.meta.pack_publisher || '';
    }
  } catch {
    if (requestId !== fetchRequestId) return;
    fetchError.value = true;
    records.value = [];
  } finally {
    if (requestId === fetchRequestId) isLoading.value = false;
  }
};

watch(searchQuery, () => {
  clearSearchTimer();
  searchTimer = setTimeout(() => {
    searchTimer = null;
    fetchStickers();
  }, 300);
});
watch(statusFilter, fetchStickers, { immediate: true });

onBeforeUnmount(clearSearchTimer);

const onTabChanged = tab => {
  if (statusFilter.value === tab.key) return;

  clearSearchTimer();
  records.value = [];
  statusFilter.value = tab.key;
};

const onPackInput = () => {
  isSettingsDirty.value = true;
};

const savePackSettings = async () => {
  if (isSavingSettings.value) return;

  isSavingSettings.value = true;
  try {
    const { data } = await StickersAPI.updateSettings({
      packName: packForm.packName.trim(),
      packPublisher: packForm.packPublisher.trim(),
    });
    packForm.packName = data?.payload?.pack_name ?? packForm.packName.trim();
    packForm.packPublisher =
      data?.payload?.pack_publisher ?? packForm.packPublisher.trim();
    isSettingsDirty.value = false;
    useAlert(t('STICKERS.SETTINGS.SAVED'));
    await fetchStickers();
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('STICKERS.SETTINGS.SAVE_FAILED')
    );
  } finally {
    isSavingSettings.value = false;
  }
};

const openCreateDialog = () => {
  editingSticker.value = null;
  isFormOpen.value = true;
};

const openEditDialog = sticker => {
  editingSticker.value = sticker;
  isFormOpen.value = true;
};

const closeFormDialog = () => {
  isFormOpen.value = false;
  editingSticker.value = null;
};

const onStickerSaved = () => {
  closeFormDialog();
  fetchStickers();
};

const stickerDimensions = sticker => {
  if (!sticker.width || !sticker.height) return '';
  return `${sticker.width}\u00d7${sticker.height}`;
};

const stickerMeta = sticker => {
  return [
    stickerDimensions(sticker),
    sticker.file_size ? formatBytes(sticker.file_size) : '',
    sticker.updated_at ? formatUpdatedAt(sticker.updated_at) : '',
  ]
    .filter(Boolean)
    .join(' \u00b7 ');
};

const toggleArchive = async sticker => {
  if (actionLoadingId.value) return;

  const willArchive = !sticker.archived;
  actionLoadingId.value = sticker.id;

  try {
    if (willArchive) {
      await StickersAPI.archive(sticker.id);
    } else {
      await StickersAPI.unarchive(sticker.id);
    }
    useAlert(
      willArchive
        ? t('STICKERS.ALERTS.ARCHIVED')
        : t('STICKERS.ALERTS.UNARCHIVED')
    );
    await fetchStickers();
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('STICKERS.ALERTS.ARCHIVE_FAILED')
    );
  } finally {
    actionLoadingId.value = null;
  }
};
</script>

<template>
  <SettingsLayout
    :is-loading="isLoading && !records.length && !fetchError"
    :loading-message="t('STICKERS.LOADING')"
    :no-records-found="!isLoading && !fetchError && !records.length"
    :no-records-message="emptyMessage"
  >
    <template #header>
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="t('STICKERS.HEADER')"
        :search-placeholder="t('STICKERS.SEARCH_PLACEHOLDER')"
      >
        <template #tabs>
          <TabBar
            :tabs="tabs"
            :initial-active-tab="activeTabIndex"
            @tab-changed="onTabChanged"
          />
        </template>
        <template v-if="records.length" #count>
          <span class="text-body-main text-n-slate-11">
            {{ t('STICKERS.COUNT', { n: records.length }) }}
          </span>
        </template>
        <template #actions>
          <Button
            :label="t('STICKERS.HEADER_BTN_TXT')"
            size="sm"
            @click="openCreateDialog"
          />
        </template>
      </BaseSettingsHeader>
    </template>

    <template #preBody>
      <form
        class="flex flex-col gap-3 p-4 mb-4 border rounded-xl border-n-weak bg-n-solid-2"
        @submit.prevent="savePackSettings"
      >
        <div class="flex flex-col gap-0.5">
          <h2 class="m-0 text-heading-3 text-n-slate-12">
            {{ t('STICKERS.SETTINGS.TITLE') }}
          </h2>
          <p class="m-0 text-label-small text-n-slate-11">
            {{ t('STICKERS.SETTINGS.DESCRIPTION') }}
          </p>
        </div>
        <div class="grid items-end grid-cols-1 gap-3 md:grid-cols-3">
          <Input
            v-model="packForm.packName"
            :label="t('STICKERS.SETTINGS.PACK_NAME_LABEL')"
            :placeholder="t('STICKERS.SETTINGS.PACK_NAME_PLACEHOLDER')"
            :disabled="isSavingSettings"
            maxlength="128"
            @update:model-value="onPackInput"
          />
          <Input
            v-model="packForm.packPublisher"
            :label="t('STICKERS.SETTINGS.PACK_PUBLISHER_LABEL')"
            :placeholder="t('STICKERS.SETTINGS.PACK_PUBLISHER_PLACEHOLDER')"
            :disabled="isSavingSettings"
            maxlength="128"
            @update:model-value="onPackInput"
          />
          <div class="flex justify-start md:justify-end">
            <Button
              type="submit"
              :label="t('STICKERS.SETTINGS.SAVE')"
              size="sm"
              :is-loading="isSavingSettings"
              :disabled="isSavingSettings"
            />
          </div>
        </div>
      </form>
    </template>

    <template #body>
      <div class="flex flex-col w-full gap-4">
        <Banner
          v-if="fetchError"
          color="ruby"
          :action-label="t('STICKERS.LIST.RETRY')"
          @action="fetchStickers"
        >
          {{ t('STICKERS.LIST.ERROR') }}
        </Banner>

        <div
          v-else-if="records.length"
          class="grid grid-cols-1 gap-4 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4"
        >
          <article
            v-for="sticker in records"
            :key="sticker.id"
            class="flex flex-col min-w-0 gap-3 p-4 border rounded-xl border-n-weak bg-n-solid-2"
          >
            <div
              class="flex items-center justify-center p-2 border rounded-lg h-28 border-n-weak bg-n-solid-1"
            >
              <img
                :src="sticker.image_url"
                :alt="sticker.title"
                class="object-contain max-h-full max-w-full"
              />
            </div>

            <div class="flex flex-col flex-1 min-w-0 gap-1">
              <div class="flex items-start justify-between gap-2">
                <h3 class="m-0 truncate text-heading-3 text-n-slate-12">
                  {{ sticker.title }}
                </h3>
                <div class="flex flex-wrap justify-end gap-1 shrink-0">
                  <span
                    v-if="sticker.animated"
                    class="px-2 py-0.5 text-label-small rounded-md bg-n-iris-3 text-n-iris-11"
                  >
                    {{ t('STICKERS.LIST.ANIMATED_BADGE') }}
                  </span>
                  <span
                    v-if="sticker.archived"
                    class="px-2 py-0.5 text-label-small rounded-md bg-n-slate-3 text-n-slate-11"
                  >
                    {{ t('STICKERS.LIST.ARCHIVED_BADGE') }}
                  </span>
                </div>
              </div>

              <span
                v-if="sticker.category"
                class="truncate text-label-small text-n-slate-11"
              >
                {{ sticker.category }}
              </span>

              <span
                v-if="stickerMeta(sticker)"
                class="truncate text-label-small text-n-slate-11"
              >
                {{ stickerMeta(sticker) }}
              </span>

              <span
                v-if="
                  sticker.effective_pack_name ||
                  sticker.effective_pack_publisher
                "
                class="truncate text-label-small text-n-slate-10"
              >
                {{
                  t('STICKERS.LIST.PACK_LABEL', {
                    name: sticker.effective_pack_name || '-',
                    publisher: sticker.effective_pack_publisher || '-',
                  })
                }}
              </span>
            </div>

            <div class="flex items-center justify-end gap-2 pt-1">
              <Button
                v-tooltip.top="t('STICKERS.LIST.ACTIONS.EDIT')"
                icon="i-woot-edit-pen"
                slate
                sm
                :aria-label="t('STICKERS.LIST.ACTIONS.EDIT')"
                @click="openEditDialog(sticker)"
              />
              <Button
                v-tooltip.top="
                  sticker.archived
                    ? t('STICKERS.LIST.ACTIONS.UNARCHIVE')
                    : t('STICKERS.LIST.ACTIONS.ARCHIVE')
                "
                :icon="
                  sticker.archived
                    ? 'i-lucide-archive-restore'
                    : 'i-lucide-archive'
                "
                slate
                sm
                :class="{
                  'hover:enabled:text-n-ruby-11 hover:enabled:bg-n-ruby-2':
                    !sticker.archived,
                }"
                :is-loading="actionLoadingId === sticker.id"
                :disabled="
                  Boolean(actionLoadingId) && actionLoadingId !== sticker.id
                "
                :aria-label="
                  sticker.archived
                    ? t('STICKERS.LIST.ACTIONS.UNARCHIVE')
                    : t('STICKERS.LIST.ACTIONS.ARCHIVE')
                "
                @click="toggleArchive(sticker)"
              />
            </div>
          </article>
        </div>
      </div>
    </template>

    <StickerFormDialog
      v-if="isFormOpen"
      :sticker="editingSticker"
      @close="closeFormDialog"
      @saved="onStickerSaved"
    />
  </SettingsLayout>
</template>
