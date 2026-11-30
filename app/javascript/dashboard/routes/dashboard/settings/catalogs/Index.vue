<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { formatBytes } from 'shared/helpers/FileHelper';
import CatalogsAPI from 'dashboard/api/catalogs';
import { formatUpdatedAt } from './helpers';

import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import CatalogFormDialog from './CatalogFormDialog.vue';

import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import {
  BaseTable,
  BaseTableRow,
  BaseTableCell,
} from 'dashboard/components-next/table';

defineOptions({
  name: 'CatalogsSettings',
});

const { t } = useI18n();

const records = ref([]);
const isLoading = ref(true);
const fetchError = ref(false);
const searchQuery = ref('');
const statusFilter = ref('active');
const actionLoadingId = ref(null);

const isFormOpen = ref(false);
const editingCatalog = ref(null);

let fetchRequestId = 0;
let searchTimer = null;

const clearSearchTimer = () => {
  if (!searchTimer) return;
  clearTimeout(searchTimer);
  searchTimer = null;
};

const tabs = computed(() => [
  { key: 'active', label: t('CATALOGS.TABS.ACTIVE') },
  { key: 'archived', label: t('CATALOGS.TABS.ARCHIVED') },
  { key: 'all', label: t('CATALOGS.TABS.ALL') },
]);

const activeTabIndex = computed(() =>
  tabs.value.findIndex(tab => tab.key === statusFilter.value)
);

const tableHeaders = computed(() => [
  t('CATALOGS.LIST.COLUMNS.CATALOG'),
  t('CATALOGS.LIST.COLUMNS.CATEGORY'),
  t('CATALOGS.LIST.COLUMNS.VALIDITY'),
  t('CATALOGS.LIST.COLUMNS.UPDATED'),
  t('CATALOGS.LIST.COLUMNS.ACTIONS'),
]);

const emptyMessage = computed(() => {
  if (searchQuery.value.trim()) return t('CATALOGS.LIST.NO_RESULTS');
  if (statusFilter.value === 'archived') return t('CATALOGS.LIST.404_ARCHIVED');
  if (statusFilter.value === 'all') return t('CATALOGS.LIST.404_ALL');
  return t('CATALOGS.LIST.404');
});

const fetchCatalogs = async () => {
  fetchRequestId += 1;
  const requestId = fetchRequestId;
  isLoading.value = true;
  fetchError.value = false;

  try {
    const { data } = await CatalogsAPI.get({
      status: statusFilter.value,
      query: searchQuery.value.trim() || undefined,
    });
    if (requestId !== fetchRequestId) return;
    records.value = data?.payload || [];
  } catch (error) {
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
    fetchCatalogs();
  }, 300);
});
watch(statusFilter, fetchCatalogs, { immediate: true });

onBeforeUnmount(clearSearchTimer);

const onTabChanged = tab => {
  if (statusFilter.value === tab.key) return;

  clearSearchTimer();
  records.value = [];
  statusFilter.value = tab.key;
};

const openCreateDialog = () => {
  editingCatalog.value = null;
  isFormOpen.value = true;
};

const openEditDialog = catalog => {
  editingCatalog.value = catalog;
  isFormOpen.value = true;
};

const closeFormDialog = () => {
  isFormOpen.value = false;
  editingCatalog.value = null;
};

const onCatalogSaved = () => {
  closeFormDialog();
  fetchCatalogs();
};

const fileSizeMeta = catalog =>
  catalog.file_size ? `· ${formatBytes(catalog.file_size)}` : '';

const toggleArchive = async catalog => {
  if (actionLoadingId.value) return;

  const willArchive = !catalog.archived;
  actionLoadingId.value = catalog.id;

  try {
    if (willArchive) {
      await CatalogsAPI.archive(catalog.id);
    } else {
      await CatalogsAPI.unarchive(catalog.id);
    }
    useAlert(
      willArchive
        ? t('CATALOGS.ALERTS.ARCHIVED')
        : t('CATALOGS.ALERTS.UNARCHIVED')
    );
    await fetchCatalogs();
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('CATALOGS.ALERTS.ARCHIVE_FAILED')
    );
  } finally {
    actionLoadingId.value = null;
  }
};
</script>

<template>
  <SettingsLayout
    :is-loading="isLoading && !records.length && !fetchError"
    :loading-message="$t('CATALOGS.LOADING')"
    :no-records-found="!isLoading && !fetchError && !records.length"
    :no-records-message="emptyMessage"
  >
    <template #header>
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="$t('CATALOGS.HEADER')"
        :search-placeholder="$t('CATALOGS.SEARCH_PLACEHOLDER')"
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
            {{ $t('CATALOGS.COUNT', { n: records.length }) }}
          </span>
        </template>
        <template #actions>
          <Button
            :label="$t('CATALOGS.HEADER_BTN_TXT')"
            size="sm"
            @click="openCreateDialog"
          />
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
      <div class="flex flex-col w-full gap-4">
        <Banner
          v-if="fetchError"
          color="ruby"
          :action-label="$t('CATALOGS.LIST.RETRY')"
          @action="fetchCatalogs"
        >
          {{ $t('CATALOGS.LIST.ERROR') }}
        </Banner>

        <template v-else>
          <ul
            v-if="records.length"
            class="flex flex-col p-0 m-0 list-none divide-y divide-n-weak md:hidden"
          >
            <li
              v-for="catalog in records"
              :key="catalog.id"
              class="flex flex-col min-w-0 gap-3 py-4 first:pt-0"
            >
              <div class="flex flex-col min-w-0 gap-1">
                <div class="flex items-center min-w-0 gap-2">
                  <span class="text-heading-3 truncate text-n-slate-12">
                    {{ catalog.title }}
                  </span>
                  <span
                    v-if="catalog.archived"
                    class="px-2 py-0.5 text-label-small rounded-md shrink-0 bg-n-slate-3 text-n-slate-11"
                  >
                    {{ $t('CATALOGS.LIST.ARCHIVED_BADGE') }}
                  </span>
                </div>
                <a
                  v-if="catalog.download_url"
                  :href="catalog.download_url"
                  target="_blank"
                  rel="noopener noreferrer"
                  class="inline-flex items-center w-fit max-w-full gap-1 text-label-small text-n-blue-11 hover:underline"
                >
                  <Icon icon="i-lucide-download" class="shrink-0 size-3.5" />
                  <span class="truncate">{{ catalog.filename }}</span>
                  <span
                    v-if="catalog.file_size"
                    class="shrink-0 text-n-slate-11"
                  >
                    {{ fileSizeMeta(catalog) }}
                  </span>
                </a>
                <span
                  v-else-if="catalog.filename"
                  class="text-label-small text-n-slate-11"
                >
                  {{ catalog.filename }}
                </span>
                <div
                  class="flex items-center min-w-0 gap-2 text-label-small text-n-slate-11"
                >
                  <span v-if="catalog.category" class="truncate">
                    {{ catalog.category }}
                  </span>
                  <span class="shrink-0">
                    {{ formatUpdatedAt(catalog.updated_at) }}
                  </span>
                </div>
                <p
                  v-if="catalog.validity_description"
                  class="p-0 m-0 text-body-main whitespace-pre-line [overflow-wrap:anywhere] text-n-slate-11"
                >
                  {{ catalog.validity_description }}
                </p>
              </div>
              <div class="flex flex-wrap items-center gap-2">
                <Button
                  :label="$t('CATALOGS.LIST.ACTIONS.EDIT')"
                  icon="i-woot-edit-pen"
                  slate
                  size="md"
                  @click="openEditDialog(catalog)"
                />
                <Button
                  :label="
                    catalog.archived
                      ? $t('CATALOGS.LIST.ACTIONS.UNARCHIVE')
                      : $t('CATALOGS.LIST.ACTIONS.ARCHIVE')
                  "
                  :icon="
                    catalog.archived
                      ? 'i-lucide-archive-restore'
                      : 'i-lucide-archive'
                  "
                  slate
                  size="md"
                  :class="{
                    'hover:enabled:text-n-ruby-11 hover:enabled:bg-n-ruby-2':
                      !catalog.archived,
                  }"
                  :is-loading="actionLoadingId === catalog.id"
                  :disabled="
                    Boolean(actionLoadingId) && actionLoadingId !== catalog.id
                  "
                  @click="toggleArchive(catalog)"
                />
              </div>
            </li>
          </ul>

          <div class="hidden w-full md:block">
            <div class="w-full overflow-x-auto">
              <BaseTable
                :headers="tableHeaders"
                :items="records"
                :loading="isLoading"
              >
                <template #row="{ items }">
                  <BaseTableRow
                    v-for="catalog in items"
                    :key="catalog.id"
                    :item="catalog"
                  >
                    <template #default>
                      <BaseTableCell class="min-w-52">
                        <div class="flex flex-col min-w-0 gap-1">
                          <div class="flex items-center min-w-0 gap-2">
                            <span
                              class="text-heading-3 truncate text-n-slate-12"
                            >
                              {{ catalog.title }}
                            </span>
                            <span
                              v-if="catalog.archived"
                              class="px-2 py-0.5 text-label-small rounded-md shrink-0 bg-n-slate-3 text-n-slate-11"
                            >
                              {{ $t('CATALOGS.LIST.ARCHIVED_BADGE') }}
                            </span>
                          </div>
                          <a
                            v-if="catalog.download_url"
                            :href="catalog.download_url"
                            target="_blank"
                            rel="noopener noreferrer"
                            class="inline-flex items-center w-fit max-w-full gap-1 text-label-small text-n-blue-11 hover:underline"
                          >
                            <Icon
                              icon="i-lucide-download"
                              class="shrink-0 size-3.5"
                            />
                            <span class="truncate">{{ catalog.filename }}</span>
                            <span
                              v-if="catalog.file_size"
                              class="shrink-0 text-n-slate-11"
                            >
                              {{ fileSizeMeta(catalog) }}
                            </span>
                          </a>
                          <span
                            v-else-if="catalog.filename"
                            class="text-label-small text-n-slate-11"
                          >
                            {{ catalog.filename }}
                          </span>
                        </div>
                      </BaseTableCell>

                      <BaseTableCell class="w-40">
                        <span class="[overflow-wrap:anywhere] line-clamp-2">
                          {{ catalog.category || '—' }}
                        </span>
                      </BaseTableCell>

                      <BaseTableCell class="min-w-48 max-w-xs">
                        <span
                          class="whitespace-pre-line [overflow-wrap:anywhere] text-n-slate-11"
                        >
                          {{ catalog.validity_description || '—' }}
                        </span>
                      </BaseTableCell>

                      <BaseTableCell class="w-32 whitespace-nowrap">
                        {{ formatUpdatedAt(catalog.updated_at) }}
                      </BaseTableCell>

                      <BaseTableCell align="end" class="w-28">
                        <div class="flex justify-end gap-3 shrink-0">
                          <Button
                            v-tooltip.top="$t('CATALOGS.LIST.ACTIONS.EDIT')"
                            icon="i-woot-edit-pen"
                            slate
                            sm
                            :aria-label="$t('CATALOGS.LIST.ACTIONS.EDIT')"
                            @click="openEditDialog(catalog)"
                          />
                          <Button
                            v-tooltip.top="
                              catalog.archived
                                ? $t('CATALOGS.LIST.ACTIONS.UNARCHIVE')
                                : $t('CATALOGS.LIST.ACTIONS.ARCHIVE')
                            "
                            :icon="
                              catalog.archived
                                ? 'i-lucide-archive-restore'
                                : 'i-lucide-archive'
                            "
                            slate
                            sm
                            :class="{
                              'hover:enabled:text-n-ruby-11 hover:enabled:bg-n-ruby-2':
                                !catalog.archived,
                            }"
                            :is-loading="actionLoadingId === catalog.id"
                            :disabled="
                              Boolean(actionLoadingId) &&
                              actionLoadingId !== catalog.id
                            "
                            :aria-label="
                              catalog.archived
                                ? $t('CATALOGS.LIST.ACTIONS.UNARCHIVE')
                                : $t('CATALOGS.LIST.ACTIONS.ARCHIVE')
                            "
                            @click="toggleArchive(catalog)"
                          />
                        </div>
                      </BaseTableCell>
                    </template>
                  </BaseTableRow>
                </template>
              </BaseTable>
            </div>
          </div>
        </template>
      </div>
    </template>

    <CatalogFormDialog
      v-if="isFormOpen"
      :catalog="editingCatalog"
      @close="closeFormDialog"
      @saved="onCatalogSaved"
    />
  </SettingsLayout>
</template>
