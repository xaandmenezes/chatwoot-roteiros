<script setup>
import {
  computed,
  nextTick,
  onBeforeUnmount,
  onMounted,
  ref,
  watch,
} from 'vue';
import { useI18n } from 'vue-i18n';
import CatalogsAPI from 'dashboard/api/catalogs';
import { formatBytes } from 'shared/helpers/FileHelper';
import {
  createAttemptKey,
  formatUpdatedAt,
  normalizeSendErrorCode,
} from './helpers';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';

const props = defineProps({
  conversationId: {
    type: Number,
    required: true,
  },
});

const emit = defineEmits(['close', 'sent']);

const { t } = useI18n();

const dialogRef = ref(null);
const catalogListRef = ref(null);
const catalogs = ref([]);
const isLoading = ref(true);
const loadError = ref(false);
const searchQuery = ref('');
const selectedCatalog = ref(null);
const selectedArchived = ref(false);
const isSending = ref(false);
const sendErrorCode = ref('');
const attemptKey = ref(null);
const showScrollHint = ref(false);

let fetchRequestId = 0;
let searchTimer = null;

const clearSearchTimer = () => {
  if (!searchTimer) return;
  clearTimeout(searchTimer);
  searchTimer = null;
};

const isDetailView = computed(() => Boolean(selectedCatalog.value));

const dialogTitle = computed(() =>
  isDetailView.value ? selectedCatalog.value.title : t('CATALOG_PICKER.TITLE')
);

const emptyMessage = computed(() =>
  searchQuery.value.trim()
    ? t('CATALOG_PICKER.NO_RESULTS')
    : t('CATALOG_PICKER.EMPTY')
);

const canSendSelected = computed(
  () => Boolean(selectedCatalog.value?.file_version) && !selectedArchived.value
);

const sendErrorMessage = computed(() => {
  switch (sendErrorCode.value) {
    case 'catalog_archived':
      return t('CATALOG_PICKER.SEND_ERROR.ARCHIVED');
    case 'catalog_changed':
      return t('CATALOG_PICKER.SEND_ERROR.CHANGED');
    case 'catalog_attempt_mismatch':
      return t('CATALOG_PICKER.SEND_ERROR.ATTEMPT_MISMATCH');
    case 'catalog_delivery_failed':
      return t('CATALOG_PICKER.SEND_ERROR.FAILED');
    default:
      return '';
  }
});

const fileMeta = catalog =>
  [catalog.category, catalog.file_size ? formatBytes(catalog.file_size) : '']
    .filter(Boolean)
    .join(' · ');

const selectedFileMeta = computed(() => {
  const catalog = selectedCatalog.value;
  if (!catalog) return '';

  return [
    catalog.category,
    catalog.file_size ? formatBytes(catalog.file_size) : '',
    catalog.updated_at ? formatUpdatedAt(catalog.updated_at) : '',
  ]
    .filter(Boolean)
    .join(' · ');
});

const fetchCatalogs = async () => {
  fetchRequestId += 1;
  const requestId = fetchRequestId;
  isLoading.value = true;
  loadError.value = false;

  try {
    const { data } = await CatalogsAPI.get({
      status: 'active',
      query: searchQuery.value.trim() || undefined,
    });
    if (requestId !== fetchRequestId) return;
    catalogs.value = data?.payload || [];
  } catch {
    if (requestId !== fetchRequestId) return;
    loadError.value = true;
    catalogs.value = [];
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

const updateScrollHint = () => {
  const list = catalogListRef.value;
  if (!list) {
    showScrollHint.value = false;
    return;
  }

  const remaining = list.scrollHeight - list.scrollTop - list.clientHeight;
  showScrollHint.value = remaining > 2;
};

watch(
  [catalogs, isLoading],
  async () => {
    await nextTick();
    updateScrollHint();
  },
  { immediate: true }
);

onMounted(() => {
  dialogRef.value?.open();
  fetchCatalogs();
  window.addEventListener('resize', updateScrollHint);
});

onBeforeUnmount(() => {
  clearSearchTimer();
  window.removeEventListener('resize', updateScrollHint);
});

const selectCatalog = catalog => {
  selectedCatalog.value = catalog;
  selectedArchived.value = Boolean(catalog.archived);
  attemptKey.value = null;
  sendErrorCode.value = '';
};

const backToList = async () => {
  selectedCatalog.value = null;
  selectedArchived.value = false;
  attemptKey.value = null;
  sendErrorCode.value = '';
  await nextTick();
  updateScrollHint();
};

const close = () => {
  if (isSending.value) return;
  emit('close');
};

const onFooterAction = () => {
  if (isDetailView.value) backToList();
  else close();
};

const refreshSelectedCatalog = async () => {
  const catalogId = selectedCatalog.value?.id;
  if (!catalogId) return;

  try {
    const { data } = await CatalogsAPI.show(catalogId);
    const freshCatalog = data?.payload;
    if (!freshCatalog) return;

    selectedCatalog.value = freshCatalog;
    selectedArchived.value = Boolean(freshCatalog.archived);
    catalogs.value = freshCatalog.archived
      ? catalogs.value.filter(catalog => catalog.id !== catalogId)
      : catalogs.value.map(catalog =>
          catalog.id === catalogId ? freshCatalog : catalog
        );
  } catch {
    // Keep the current catalog so the agent can retry the delivery.
  }
};

const handleSendError = async error => {
  const code = error?.response?.data?.error;
  sendErrorCode.value = normalizeSendErrorCode(code);

  if (code === 'catalog_archived') {
    selectedArchived.value = true;
    await refreshSelectedCatalog();
  } else if (code === 'catalog_changed') {
    await refreshSelectedCatalog();
  } else if (code === 'catalog_attempt_mismatch') {
    attemptKey.value = null;
  }
};

const sendSelected = async () => {
  const catalog = selectedCatalog.value;
  if (isSending.value || !catalog || !canSendSelected.value) return;

  isSending.value = true;
  sendErrorCode.value = '';

  try {
    attemptKey.value ||= createAttemptKey();
    const { data } = await CatalogsAPI.deliver({
      conversationId: props.conversationId,
      catalogId: catalog.id,
      attemptKey: attemptKey.value,
      fileVersion: catalog.file_version,
    });

    const message = data?.payload?.message;
    if (!message) throw new Error('catalog_delivery_without_message');

    attemptKey.value = null;
    emit('sent', message);
  } catch (error) {
    await handleSendError(error);
  } finally {
    isSending.value = false;
  }
};
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="dialogTitle"
    :show-cancel-button="false"
    :show-confirm-button="false"
    :disable-close="isSending"
    width="xl"
    @close="close"
  >
    <div v-if="!isDetailView" class="flex flex-col min-w-0 gap-3">
      <Input
        v-model="searchQuery"
        type="search"
        size="sm"
        autofocus
        :aria-label="$t('CATALOG_PICKER.SEARCH_PLACEHOLDER')"
        :placeholder="$t('CATALOG_PICKER.SEARCH_PLACEHOLDER')"
      />

      <div
        v-if="isLoading && !catalogs.length"
        role="status"
        class="flex items-center justify-center gap-2 py-8 text-body-main text-n-slate-11"
      >
        <Spinner />
        {{ $t('CATALOG_PICKER.LOADING') }}
      </div>

      <Banner
        v-else-if="loadError"
        color="ruby"
        role="alert"
        :action-label="$t('CATALOG_PICKER.RETRY')"
        @action="fetchCatalogs"
      >
        {{ $t('CATALOG_PICKER.LOAD_ERROR') }}
      </Banner>

      <p
        v-else-if="!catalogs.length"
        role="status"
        class="py-8 m-0 text-center text-body-main text-n-slate-11"
      >
        {{ emptyMessage }}
      </p>

      <div v-else class="relative min-w-0">
        <ul
          ref="catalogListRef"
          role="list"
          class="flex flex-col min-w-0 gap-1 p-0 m-0 pb-1 overflow-y-auto overscroll-contain list-none max-h-[min(24rem,55dvh)]"
          @scroll="updateScrollHint"
        >
          <li v-for="catalog in catalogs" :key="catalog.id">
            <button
              type="button"
              class="flex items-center w-full min-w-0 gap-3 p-3 text-start transition-colors rounded-lg hover:bg-n-alpha-2 focus-visible:outline focus-visible:outline-1 focus-visible:outline-n-brand"
              @click="selectCatalog(catalog)"
            >
              <Icon
                icon="i-ph-file-pdf"
                class="size-5 shrink-0 text-n-slate-11"
              />
              <span class="flex flex-col flex-1 min-w-0 gap-1">
                <span class="text-heading-3 truncate text-n-slate-12">
                  {{ catalog.title }}
                </span>
                <span
                  v-if="fileMeta(catalog)"
                  class="text-label-small truncate text-n-slate-11"
                >
                  {{ fileMeta(catalog) }}
                </span>
              </span>
              <Icon
                icon="i-lucide-chevron-right"
                class="size-4 shrink-0 text-n-slate-10"
              />
            </button>
          </li>
        </ul>
        <div
          v-if="showScrollHint"
          aria-hidden="true"
          data-test="catalog-scroll-hint"
          class="pointer-events-none absolute inset-x-0 bottom-0 h-8 rounded-b-lg bg-gradient-to-t from-n-background to-transparent"
        />
      </div>
    </div>

    <div v-else class="flex flex-col min-w-0 gap-4">
      <div class="flex items-center min-w-0 gap-3">
        <Icon icon="i-ph-file-pdf" class="size-5 shrink-0 text-n-slate-11" />
        <div class="flex flex-col flex-1 min-w-0">
          <a
            v-if="selectedCatalog.download_url"
            :href="selectedCatalog.download_url"
            target="_blank"
            rel="noopener noreferrer"
            :aria-label="`${$t('CATALOG_PICKER.OPEN_PDF')}: ${selectedCatalog.filename}`"
            class="inline-flex items-center w-fit max-w-full gap-1 text-heading-3 text-n-blue-11 hover:underline"
          >
            <span class="truncate">{{ selectedCatalog.filename }}</span>
            <Icon icon="i-lucide-external-link" class="shrink-0 size-3.5" />
          </a>
          <span v-else class="text-heading-3 truncate text-n-slate-12">
            {{ selectedCatalog.filename }}
          </span>
          <span
            v-if="selectedFileMeta"
            class="text-label-small break-words text-n-slate-11"
          >
            {{ selectedFileMeta }}
          </span>
        </div>
      </div>

      <p
        v-if="selectedCatalog.validity_description"
        class="p-0 m-0 overflow-y-auto text-body-main whitespace-pre-line break-words text-n-slate-12 max-h-64"
      >
        {{ selectedCatalog.validity_description }}
      </p>

      <Banner v-if="selectedArchived" color="amber" role="status">
        {{ $t('CATALOG_PICKER.SEND_ERROR.ARCHIVED') }}
      </Banner>
      <Banner v-else-if="sendErrorMessage" color="ruby" role="alert">
        {{ sendErrorMessage }}
      </Banner>
    </div>

    <template #footer>
      <div class="flex items-center w-full gap-3">
        <Button
          variant="faded"
          color="slate"
          type="button"
          class="w-full"
          :label="
            isDetailView
              ? $t('CATALOG_PICKER.BACK')
              : $t('CATALOG_PICKER.CLOSE')
          "
          :disabled="isSending"
          @click="onFooterAction"
        />
        <Button
          v-if="isDetailView"
          type="button"
          class="w-full"
          :label="$t('CATALOG_PICKER.SEND')"
          :is-loading="isSending"
          :disabled="!canSendSelected || isSending"
          @click="sendSelected"
        />
      </div>
    </template>
  </Dialog>
</template>
