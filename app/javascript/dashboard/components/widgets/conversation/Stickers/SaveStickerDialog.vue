<script setup>
import { onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import StickersAPI from 'dashboard/api/stickers';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  messageId: {
    type: [Number, String],
    required: true,
  },
  imageUrl: {
    type: String,
    default: '',
  },
});

const emit = defineEmits(['close', 'saved']);

const { t } = useI18n();

const dialogRef = ref(null);
const isSaving = ref(false);
const serverError = ref('');

const form = reactive({
  title: '',
  category: '',
  packName: '',
  packPublisher: '',
});

const errors = reactive({
  title: '',
});

onMounted(() => {
  dialogRef.value?.open();
});

watch(
  () => form.title,
  () => {
    if (form.title.trim()) errors.title = '';
  }
);

const close = () => {
  if (!isSaving.value) emit('close');
};

const resolveSaveError = error => {
  if (error?.response?.data?.error === 'sticker_source_invalid') {
    return t('SAVE_STICKER.ERRORS.SOURCE_INVALID');
  }

  return (
    error?.response?.data?.message ||
    error?.response?.data?.errors?.[0] ||
    t('SAVE_STICKER.ALERTS.SAVE_FAILED')
  );
};

const submit = async () => {
  if (isSaving.value) return;

  errors.title = form.title.trim() ? '' : t('SAVE_STICKER.FORM.TITLE.REQUIRED');
  if (errors.title) return;

  isSaving.value = true;
  serverError.value = '';

  try {
    const { data } = await StickersAPI.saveFromMessage({
      conversationId: props.conversationId,
      messageId: props.messageId,
      title: form.title.trim(),
      category: form.category.trim(),
      packName: form.packName.trim(),
      packPublisher: form.packPublisher.trim(),
    });
    useAlert(t('SAVE_STICKER.ALERTS.SAVED'));
    emit('saved', data?.payload);
  } catch (error) {
    serverError.value = resolveSaveError(error);
  } finally {
    isSaving.value = false;
  }
};
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="t('SAVE_STICKER.TITLE')"
    :confirm-button-label="t('SAVE_STICKER.SUBMIT')"
    :disable-confirm-button="isSaving"
    :disable-close="isSaving"
    :is-loading="isSaving"
    width="lg"
    @confirm="submit"
    @close="close"
  >
    <div class="flex flex-col gap-4">
      <div
        v-if="imageUrl"
        class="flex items-center justify-center p-3 border rounded-xl border-n-weak bg-n-alpha-1"
      >
        <img
          :src="imageUrl"
          :alt="form.title || t('CHAT_LIST.ATTACHMENTS.sticker.CONTENT')"
          class="object-contain size-20"
        />
      </div>

      <Banner v-if="serverError" color="ruby" role="alert">
        {{ serverError }}
      </Banner>

      <Input
        v-model="form.title"
        :label="t('SAVE_STICKER.FORM.TITLE.LABEL')"
        :placeholder="t('SAVE_STICKER.FORM.TITLE.PLACEHOLDER')"
        :message="errors.title"
        :message-type="errors.title ? 'error' : 'info'"
        :disabled="isSaving"
        maxlength="255"
        autofocus
      />

      <Input
        v-model="form.category"
        :label="t('SAVE_STICKER.FORM.CATEGORY.LABEL')"
        :placeholder="t('SAVE_STICKER.FORM.CATEGORY.PLACEHOLDER')"
        :disabled="isSaving"
        maxlength="255"
      />

      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <Input
          v-model="form.packName"
          :label="t('SAVE_STICKER.FORM.PACK_NAME.LABEL')"
          :placeholder="t('SAVE_STICKER.FORM.PACK_NAME.PLACEHOLDER')"
          :disabled="isSaving"
          maxlength="128"
        />

        <Input
          v-model="form.packPublisher"
          :label="t('SAVE_STICKER.FORM.PACK_PUBLISHER.LABEL')"
          :placeholder="t('SAVE_STICKER.FORM.PACK_PUBLISHER.PLACEHOLDER')"
          :disabled="isSaving"
          maxlength="128"
        />
      </div>
    </div>
  </Dialog>
</template>
