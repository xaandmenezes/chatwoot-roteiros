<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import StickersAPI from 'dashboard/api/stickers';
import MessagePreview from 'dashboard/components/widgets/conversation/MessagePreview.vue';
import { createAttemptKey, normalizeSendErrorCode } from './helpers';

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
  inReplyTo: {
    type: Object,
    default: null,
  },
});

const emit = defineEmits(['close', 'sent']);

const { t } = useI18n();

const dialogRef = ref(null);
const stickers = ref([]);
const isLoading = ref(true);
const loadError = ref(false);
const searchQuery = ref('');
const isSending = ref(false);
const sendingStickerId = ref(null);
const sendErrorCode = ref('');
const attemptKey = ref(null);
const activeStickerId = ref(null);
const archivedStickerIds = ref({});

let fetchRequestId = 0;
let searchTimer = null;

const clearSearchTimer = () => {
  if (!searchTimer) return;
  clearTimeout(searchTimer);
  searchTimer = null;
};

const emptyMessage = computed(() =>
  searchQuery.value.trim()
    ? t('STICKER_PICKER.NO_RESULTS')
    : t('STICKER_PICKER.EMPTY')
);

const sendErrorMessage = computed(() => {
  switch (sendErrorCode.value) {
    case 'sticker_archived':
      return t('STICKER_PICKER.SEND_ERROR.ARCHIVED');
    case 'sticker_changed':
      return t('STICKER_PICKER.SEND_ERROR.CHANGED');
    case 'sticker_attempt_mismatch':
      return t('STICKER_PICKER.SEND_ERROR.ATTEMPT_MISMATCH');
    case 'sticker_channel_unsupported':
      return t('STICKER_PICKER.SEND_ERROR.CHANNEL_UNSUPPORTED');
    case 'sticker_invalid_reply_target':
      return t('STICKER_PICKER.SEND_ERROR.INVALID_REPLY_TARGET');
    case 'sticker_delivery_failed':
      return t('STICKER_PICKER.SEND_ERROR.FAILED');
    default:
      return '';
  }
});

const fetchStickers = async () => {
  fetchRequestId += 1;
  const requestId = fetchRequestId;
  isLoading.value = true;
  loadError.value = false;

  try {
    const { data } = await StickersAPI.get({
      status: 'active',
      query: searchQuery.value.trim() || undefined,
    });
    if (requestId !== fetchRequestId) return;
    stickers.value = data?.payload || [];
  } catch {
    if (requestId !== fetchRequestId) return;
    loadError.value = true;
    stickers.value = [];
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

onMounted(() => {
  dialogRef.value?.open();
  fetchStickers();
});

onBeforeUnmount(clearSearchTimer);

const close = () => {
  if (isSending.value) return;
  emit('close');
};

const isStickerDisabled = sticker =>
  isSending.value ||
  Boolean(sticker.archived) ||
  Boolean(archivedStickerIds.value[sticker.id]) ||
  !sticker.file_version;

const refreshSticker = async stickerId => {
  try {
    const { data } = await StickersAPI.show(stickerId);
    const freshSticker = data?.payload;
    if (!freshSticker) return;

    if (freshSticker.archived) {
      archivedStickerIds.value = {
        ...archivedStickerIds.value,
        [stickerId]: true,
      };
    }

    stickers.value = stickers.value.map(item =>
      item.id === stickerId ? freshSticker : item
    );
  } catch {
    // Keep existing sticker state if refresh fails.
  }
};

const handleSendError = async (sticker, error) => {
  const code = error?.response?.data?.error;
  sendErrorCode.value = normalizeSendErrorCode(code);

  if (code === 'sticker_archived') {
    archivedStickerIds.value = {
      ...archivedStickerIds.value,
      [sticker.id]: true,
    };
    await refreshSticker(sticker.id);
  } else if (code === 'sticker_changed') {
    await refreshSticker(sticker.id);
  } else if (
    code === 'sticker_attempt_mismatch' ||
    code === 'sticker_channel_unsupported' ||
    code === 'sticker_invalid_reply_target'
  ) {
    attemptKey.value = null;
  }
};

const sendSticker = async sticker => {
  if (!sticker || isStickerDisabled(sticker)) return;

  if (activeStickerId.value !== sticker.id) {
    activeStickerId.value = sticker.id;
    attemptKey.value = null;
  }

  isSending.value = true;
  sendingStickerId.value = sticker.id;
  sendErrorCode.value = '';

  try {
    attemptKey.value ||= createAttemptKey();
    const { data } = await StickersAPI.deliver({
      conversationId: props.conversationId,
      stickerId: sticker.id,
      attemptKey: attemptKey.value,
      fileVersion: sticker.file_version,
      inReplyToId: props.inReplyTo?.id ?? null,
    });

    const message = data?.payload?.message;
    if (!message) throw new Error('sticker_delivery_without_message');

    attemptKey.value = null;
    activeStickerId.value = null;
    emit('sent', message);
  } catch (error) {
    await handleSendError(sticker, error);
  } finally {
    isSending.value = false;
    sendingStickerId.value = null;
  }
};
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="t('STICKER_PICKER.TITLE')"
    :show-cancel-button="false"
    :show-confirm-button="false"
    :disable-close="isSending"
    width="xl"
    @close="close"
  >
    <div class="flex flex-col min-w-0 gap-3">
      <div
        v-if="inReplyTo"
        data-test="sticker-reply-banner"
        class="flex items-center min-w-0 gap-2 px-3 py-2 text-xs rounded-lg bg-n-alpha-1 text-n-slate-11"
      >
        <Icon icon="i-lucide-reply" class="size-3.5 shrink-0" />
        <span class="font-medium shrink-0 text-n-slate-12">
          {{ t('STICKER_PICKER.REPLYING_TO') }}
        </span>
        <MessagePreview
          :message="inReplyTo"
          :show-message-type="false"
          :default-empty-message="t('CONVERSATION.REPLY_MESSAGE_NOT_FOUND')"
          class="flex-1 min-w-0"
        />
      </div>

      <Input
        v-model="searchQuery"
        type="search"
        size="sm"
        autofocus
        :disabled="isSending"
        :aria-label="t('STICKER_PICKER.SEARCH_PLACEHOLDER')"
        :placeholder="t('STICKER_PICKER.SEARCH_PLACEHOLDER')"
      />

      <Banner v-if="sendErrorMessage" color="ruby" role="alert">
        {{ sendErrorMessage }}
      </Banner>

      <div
        v-if="isLoading && !stickers.length"
        role="status"
        class="flex items-center justify-center gap-2 py-8 text-body-main text-n-slate-11"
      >
        <Spinner />
        {{ t('STICKER_PICKER.LOADING') }}
      </div>

      <Banner
        v-else-if="loadError"
        color="ruby"
        role="alert"
        :action-label="t('STICKER_PICKER.RETRY')"
        @action="fetchStickers"
      >
        {{ t('STICKER_PICKER.LOAD_ERROR') }}
      </Banner>

      <p
        v-else-if="!stickers.length"
        role="status"
        class="py-8 m-0 text-center text-body-main text-n-slate-11"
      >
        {{ emptyMessage }}
      </p>

      <ul
        v-else
        role="list"
        class="grid grid-cols-3 gap-2 p-0 m-0 overflow-y-auto overscroll-contain list-none sm:grid-cols-4 max-h-[min(24rem,55dvh)]"
      >
        <li v-for="sticker in stickers" :key="sticker.id">
          <button
            type="button"
            :disabled="isStickerDisabled(sticker)"
            :aria-label="sticker.title"
            class="relative flex flex-col items-center justify-center w-full gap-1.5 p-2 transition-colors border rounded-xl border-n-weak bg-n-solid-1 hover:enabled:bg-n-alpha-2 disabled:opacity-50 disabled:cursor-not-allowed focus-visible:outline focus-visible:outline-1 focus-visible:outline-n-brand"
            @click="sendSticker(sticker)"
          >
            <div class="relative flex items-center justify-center size-16">
              <img
                :src="sticker.image_url"
                :alt="sticker.title"
                class="object-contain max-w-full max-h-full"
              />
              <div
                v-if="sendingStickerId === sticker.id"
                class="absolute inset-0 flex items-center justify-center rounded-lg bg-n-solid-1/75"
              >
                <Spinner />
              </div>
            </div>
            <span class="w-full truncate text-label-small text-n-slate-11">
              {{ sticker.title }}
            </span>
          </button>
        </li>
      </ul>
    </div>

    <template #footer>
      <div class="flex items-center w-full">
        <Button
          variant="faded"
          color="slate"
          type="button"
          class="w-full"
          :label="t('STICKER_PICKER.CLOSE')"
          :disabled="isSending"
          @click="close"
        />
      </div>
    </template>
  </Dialog>
</template>
