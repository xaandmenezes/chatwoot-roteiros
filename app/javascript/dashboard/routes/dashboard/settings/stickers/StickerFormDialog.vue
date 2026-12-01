<script setup>
import {
  computed,
  onBeforeUnmount,
  onMounted,
  reactive,
  ref,
  watch,
} from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { formatBytes } from 'shared/helpers/FileHelper';
import StickersAPI from 'dashboard/api/stickers';
import { ALLOWED_STICKER_ACCEPT, validateStickerFile } from './helpers';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  sticker: {
    type: Object,
    default: null,
  },
});

const emit = defineEmits(['close', 'saved']);

const { t } = useI18n();

const fileErrorMessage = errorKey => {
  switch (errorKey) {
    case 'required':
      return t('STICKERS.FORM.FILE.REQUIRED');
    case 'invalidType':
      return t('STICKERS.FORM.FILE.INVALID_TYPE');
    case 'tooLarge':
      return t('STICKERS.FORM.FILE.TOO_LARGE');
    case 'animatedTooLarge':
      return t('STICKERS.FORM.FILE.ANIMATED_TOO_LARGE');
    case 'animatedInvalidDimensions':
      return t('STICKERS.FORM.FILE.ANIMATED_INVALID_DIMENSIONS');
    default:
      return '';
  }
};

const dialogRef = ref(null);
const fileInputRef = ref(null);
const selectedFile = ref(null);
const previewObjectUrl = ref('');
const isValidatingFile = ref(false);
const isSaving = ref(false);
const uploadProgress = ref(0);
const errors = reactive({ title: '', file: '' });

const form = reactive({
  title: '',
  category: '',
  packName: '',
  packPublisher: '',
});

let fileValidationRequestId = 0;

const isEdit = computed(() => Boolean(props.sticker?.id));

const revokePreviewUrl = () => {
  if (!previewObjectUrl.value) return;
  globalThis.URL?.revokeObjectURL?.(previewObjectUrl.value);
  previewObjectUrl.value = '';
};

onMounted(() => {
  if (isEdit.value) {
    form.title = props.sticker.title || '';
    form.category = props.sticker.category || '';
    form.packName = props.sticker.pack_name || '';
    form.packPublisher = props.sticker.pack_publisher || '';
  }
  dialogRef.value?.open();
});

onBeforeUnmount(revokePreviewUrl);

const close = () => {
  if (!isSaving.value) emit('close');
};

watch(
  () => form.title,
  () => {
    if (form.title.trim()) errors.title = '';
  }
);

const selectFile = async event => {
  const file = event.target.files?.[0];
  if (!file) return;

  fileValidationRequestId += 1;
  const requestId = fileValidationRequestId;
  isValidatingFile.value = true;

  try {
    const errorKey = await validateStickerFile(file);
    if (requestId !== fileValidationRequestId) return;

    if (errorKey) {
      revokePreviewUrl();
      selectedFile.value = null;
      errors.file = fileErrorMessage(errorKey);
      event.target.value = '';
      return;
    }

    revokePreviewUrl();
    selectedFile.value = file;
    previewObjectUrl.value = globalThis.URL?.createObjectURL?.(file) || '';
    errors.file = '';
    if (!isEdit.value && !form.title.trim()) {
      form.title = file.name.replace(/\.(png|jpe?g|gif|webp)$/i, '');
    }
  } finally {
    if (requestId === fileValidationRequestId) isValidatingFile.value = false;
  }
};

const removeFile = () => {
  fileValidationRequestId += 1;
  isValidatingFile.value = false;
  revokePreviewUrl();
  selectedFile.value = null;
  errors.file = '';
  if (fileInputRef.value) fileInputRef.value.value = '';
};

const buildFormData = () => {
  const formData = new FormData();
  formData.append('sticker[title]', form.title.trim());
  formData.append('sticker[category]', form.category.trim());
  formData.append('sticker[pack_name]', form.packName.trim());
  formData.append('sticker[pack_publisher]', form.packPublisher.trim());
  if (selectedFile.value) {
    formData.append('sticker[file]', selectedFile.value);
  }
  return formData;
};

const submit = async () => {
  if (isSaving.value || isValidatingFile.value) return;

  let fileErrorKey = '';
  if (selectedFile.value) {
    fileErrorKey = await validateStickerFile(selectedFile.value);
  } else if (!isEdit.value) {
    fileErrorKey = 'required';
  }

  errors.title = form.title.trim() ? '' : t('STICKERS.FORM.TITLE.REQUIRED');
  errors.file = fileErrorMessage(fileErrorKey);

  if (errors.title || errors.file) return;

  isSaving.value = true;
  uploadProgress.value = 0;

  const onUploadProgress = event => {
    uploadProgress.value = event.total
      ? Math.round((event.loaded * 100) / event.total)
      : 0;
  };

  try {
    const formData = buildFormData();
    if (isEdit.value) {
      await StickersAPI.update(props.sticker.id, formData, onUploadProgress);
    } else {
      await StickersAPI.create(formData, onUploadProgress);
    }
    useAlert(t('STICKERS.ALERTS.SAVED'));
    emit('saved');
  } catch (error) {
    useAlert(
      error?.response?.data?.message ||
        error?.response?.data?.errors?.[0] ||
        t('STICKERS.ALERTS.SAVE_FAILED')
    );
  } finally {
    isSaving.value = false;
  }
};

const previewUrl = computed(() => {
  if (previewObjectUrl.value) return previewObjectUrl.value;
  if (!selectedFile.value && props.sticker?.image_url) {
    return props.sticker.image_url;
  }
  return '';
});

const currentFileLabel = computed(() => {
  if (selectedFile.value) return selectedFile.value.name;
  if (props.sticker?.filename) return props.sticker.filename;
  return '';
});

const currentFileSize = computed(() => {
  if (selectedFile.value) return formatBytes(selectedFile.value.size);
  if (props.sticker?.file_size) return formatBytes(props.sticker.file_size);
  return '';
});
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="
      isEdit ? t('STICKERS.FORM.EDIT_TITLE') : t('STICKERS.FORM.ADD_TITLE')
    "
    :confirm-button-label="t('STICKERS.FORM.SUBMIT')"
    :disable-confirm-button="isSaving || isValidatingFile"
    :disable-close="isSaving"
    :is-loading="isSaving"
    width="xl"
    @confirm="submit"
    @close="close"
  >
    <div class="flex flex-col gap-4">
      <Input
        v-model="form.title"
        :label="t('STICKERS.FORM.TITLE.LABEL')"
        :placeholder="t('STICKERS.FORM.TITLE.PLACEHOLDER')"
        :message="errors.title"
        :message-type="errors.title ? 'error' : 'info'"
        :disabled="isSaving"
        maxlength="255"
      />

      <Input
        v-model="form.category"
        :label="t('STICKERS.FORM.CATEGORY.LABEL')"
        :placeholder="t('STICKERS.FORM.CATEGORY.PLACEHOLDER')"
        :disabled="isSaving"
        maxlength="255"
      />

      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <Input
          v-model="form.packName"
          :label="t('STICKERS.FORM.PACK_NAME.LABEL')"
          :placeholder="t('STICKERS.FORM.PACK_NAME.PLACEHOLDER')"
          :disabled="isSaving"
          maxlength="128"
        />

        <Input
          v-model="form.packPublisher"
          :label="t('STICKERS.FORM.PACK_PUBLISHER.LABEL')"
          :placeholder="t('STICKERS.FORM.PACK_PUBLISHER.PLACEHOLDER')"
          :disabled="isSaving"
          maxlength="128"
        />
      </div>

      <div class="flex flex-col gap-2">
        <label for="sticker-image-file" class="text-heading-3 text-n-slate-12">
          {{ t('STICKERS.FORM.FILE.LABEL') }}
        </label>
        <input
          id="sticker-image-file"
          ref="fileInputRef"
          type="file"
          :accept="ALLOWED_STICKER_ACCEPT"
          :disabled="isSaving"
          class="sr-only"
          @change="selectFile"
        />
        <div
          class="flex items-center gap-3 p-3 transition-colors border rounded-xl"
          :class="errors.file ? 'border-n-ruby-8' : 'border-n-weak'"
        >
          <span
            class="flex items-center justify-center overflow-hidden border rounded-lg size-14 shrink-0 border-n-weak bg-n-solid-1"
          >
            <img
              v-if="previewUrl"
              :src="previewUrl"
              :alt="form.title || currentFileLabel"
              class="object-contain size-full"
            />
            <Icon
              v-else
              icon="i-lucide-sticker"
              class="size-6 text-n-slate-11"
            />
          </span>
          <div class="flex flex-col flex-1 min-w-0 gap-1">
            <span class="truncate text-heading-3 text-n-slate-12">
              {{ currentFileLabel || t('STICKERS.FORM.FILE.NONE') }}
            </span>
            <span class="text-label-small text-n-slate-11">
              {{ currentFileSize || t('STICKERS.FORM.FILE.HINT') }}
            </span>
          </div>
          <Button
            type="button"
            ghost
            slate
            size="sm"
            :disabled="isSaving"
            :label="
              currentFileLabel
                ? t('STICKERS.FORM.FILE.REPLACE')
                : t('STICKERS.FORM.FILE.CHOOSE')
            "
            @click="fileInputRef?.click()"
          />
          <Button
            v-if="selectedFile"
            type="button"
            ghost
            slate
            size="sm"
            icon="i-lucide-x"
            :aria-label="t('STICKERS.FORM.FILE.REMOVE')"
            :disabled="isSaving"
            @click="removeFile"
          />
        </div>
        <p v-if="errors.file" role="alert" class="m-0 text-xs text-n-ruby-9">
          {{ errors.file }}
        </p>
      </div>

      <template v-if="isSaving && selectedFile">
        <p role="status" class="m-0 text-body-main text-n-slate-11">
          {{ t('STICKERS.FORM.UPLOADING', { percent: uploadProgress }) }}
        </p>
        <progress
          :value="uploadProgress"
          max="100"
          :aria-label="t('STICKERS.FORM.FILE.LABEL')"
          class="h-1.5 w-full overflow-hidden border-0 rounded-full appearance-none bg-n-slate-3 [&::-webkit-progress-bar]:rounded-full [&::-webkit-progress-bar]:bg-n-slate-3 [&::-webkit-progress-value]:rounded-full [&::-webkit-progress-value]:bg-n-brand [&::-moz-progress-bar]:bg-n-brand"
        />
      </template>
    </div>
  </Dialog>
</template>
