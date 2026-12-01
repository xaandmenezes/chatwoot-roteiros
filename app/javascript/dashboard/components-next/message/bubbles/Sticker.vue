<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { downloadFile } from '@chatwoot/utils';
import { useAlert } from 'dashboard/composables';
import { useLoadWithRetry } from 'dashboard/composables/loadWithRetry';
import { useMapGetter } from 'dashboard/composables/store';
import { MESSAGE_STATUS } from '../constants';
import { useMessageContext } from '../provider.js';
import BaseBubble from './Base.vue';
import Button from 'next/button/Button.vue';
import Icon from 'next/icon/Icon.vue';
import SaveStickerDialog from 'dashboard/components/widgets/conversation/Stickers/SaveStickerDialog.vue';

const { t } = useI18n();

const {
  id: messageId,
  conversationId,
  attachments,
  contentAttributes,
  status,
} = useMessageContext();

const currentRole = useMapGetter('getCurrentRole');
const isAdmin = computed(() => currentRole.value === 'administrator');
const isMessageDeleted = computed(() =>
  Boolean(contentAttributes?.value?.deleted)
);
const isFailedOrProcessing = computed(
  () =>
    status?.value === MESSAGE_STATUS.FAILED ||
    status?.value === MESSAGE_STATUS.PROGRESS
);
const canSaveToLibrary = computed(
  () =>
    isAdmin.value &&
    !isMessageDeleted.value &&
    !isFailedOrProcessing.value &&
    Boolean(messageId?.value)
);

const attachment = computed(() => attachments.value?.[0] || {});

const { isLoaded, hasError, loadWithRetry } = useLoadWithRetry();
const isDownloading = ref(false);
const showSaveDialog = ref(false);

watch(
  () => attachment.value?.dataUrl,
  (url, prevUrl) => {
    if (url) {
      if (prevUrl !== undefined) hasError.value = false;
      loadWithRetry(url);
    } else {
      hasError.value = true;
    }
  },
  { immediate: true }
);

const handleImageError = () => {
  hasError.value = true;
};

const downloadAttachment = async () => {
  const { fileType, dataUrl, extension } = attachment.value;
  if (!dataUrl || isDownloading.value) return;

  try {
    isDownloading.value = true;
    await downloadFile({ url: dataUrl, type: fileType, extension });
  } catch {
    useAlert(t('GALLERY_VIEW.ERROR_DOWNLOADING'));
  } finally {
    isDownloading.value = false;
  }
};

const openSaveDialog = () => {
  showSaveDialog.value = true;
};

const closeSaveDialog = () => {
  showSaveDialog.value = false;
};
</script>

<template>
  <BaseBubble transparent class="p-1" data-bubble-name="sticker">
    <div
      v-if="hasError"
      class="flex items-center gap-1.5 px-3 py-2 text-xs text-center rounded-lg bg-n-slate-3 text-n-slate-11"
    >
      <Icon
        icon="i-lucide-circle-off"
        class="size-4 shrink-0 text-n-slate-11"
      />
      <p class="mb-0 text-n-slate-11">
        {{ t('COMPONENTS.MEDIA.STICKER_UNAVAILABLE') }}
      </p>
    </div>
    <div v-else-if="isLoaded" class="relative group rounded-lg">
      <img
        class="skip-context-menu max-h-[10rem] max-w-[10rem] h-auto w-auto object-contain select-none"
        :src="attachment.dataUrl"
        :width="attachment.width"
        :height="attachment.height"
        :alt="t('CHAT_LIST.ATTACHMENTS.sticker.CONTENT')"
        @error="handleImageError"
      />
      <div
        class="absolute bottom-1 end-1 flex gap-1.5 opacity-0 transition-opacity group-hover:opacity-100 group-focus-within:opacity-100"
      >
        <Button
          v-if="canSaveToLibrary"
          v-tooltip.top="t('SAVE_STICKER.OPEN')"
          xs
          solid
          slate
          icon="i-lucide-bookmark-plus"
          class="opacity-85 hover:opacity-100"
          :aria-label="t('SAVE_STICKER.OPEN')"
          @click.stop="openSaveDialog"
        />
        <Button
          v-tooltip.top="t('CONVERSATION.DOWNLOAD')"
          xs
          solid
          slate
          icon="i-lucide-download"
          class="opacity-85 hover:opacity-100"
          :aria-label="t('CONVERSATION.DOWNLOAD')"
          :is-loading="isDownloading"
          :disabled="isDownloading"
          @click.stop="downloadAttachment"
        />
      </div>
    </div>
  </BaseBubble>
  <SaveStickerDialog
    v-if="showSaveDialog"
    :conversation-id="conversationId"
    :message-id="messageId"
    :image-url="attachment.dataUrl"
    @close="closeSaveDialog"
    @saved="closeSaveDialog"
  />
</template>
