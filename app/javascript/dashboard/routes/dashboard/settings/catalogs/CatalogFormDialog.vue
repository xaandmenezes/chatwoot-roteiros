<script setup>
import { computed, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { formatBytes } from 'shared/helpers/FileHelper';
import CatalogsAPI from 'dashboard/api/catalogs';
import { validatePdfFile } from './helpers';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  catalog: {
    type: Object,
    default: null,
  },
});

const emit = defineEmits(['close', 'saved']);

const { t } = useI18n();

const fileErrorMessage = errorKey => {
  switch (errorKey) {
    case 'required':
      return t('CATALOGS.FORM.FILE.REQUIRED');
    case 'invalidType':
      return t('CATALOGS.FORM.FILE.INVALID_TYPE');
    case 'tooLarge':
      return t('CATALOGS.FORM.FILE.TOO_LARGE');
    default:
      return '';
  }
};

const dialogRef = ref(null);
const fileInputRef = ref(null);
const selectedFile = ref(null);
const isSaving = ref(false);
const uploadProgress = ref(0);
const errors = reactive({ title: '', file: '' });

const form = reactive({
  title: '',
  category: '',
  validityDescription: '',
});

const isEdit = computed(() => Boolean(props.catalog?.id));

onMounted(() => {
  if (isEdit.value) {
    form.title = props.catalog.title || '';
    form.category = props.catalog.category || '';
    form.validityDescription = props.catalog.validity_description || '';
  }
  dialogRef.value?.open();
});

const close = () => {
  if (!isSaving.value) emit('close');
};

watch(
  () => form.title,
  () => {
    if (form.title.trim()) errors.title = '';
  }
);

const selectFile = event => {
  const file = event.target.files?.[0];
  if (!file) return;

  const errorKey = validatePdfFile(file);
  if (errorKey) {
    selectedFile.value = null;
    errors.file = fileErrorMessage(errorKey);
    event.target.value = '';
    return;
  }

  selectedFile.value = file;
  errors.file = '';
  if (!isEdit.value && !form.title.trim()) {
    form.title = file.name.replace(/\.pdf$/i, '');
  }
};

const removeFile = () => {
  selectedFile.value = null;
  errors.file = '';
  if (fileInputRef.value) fileInputRef.value.value = '';
};

const buildFormData = () => {
  const formData = new FormData();
  formData.append('catalog[title]', form.title.trim());
  formData.append('catalog[category]', form.category.trim());
  formData.append(
    'catalog[validity_description]',
    form.validityDescription.trim()
  );
  if (selectedFile.value) {
    formData.append('catalog[file]', selectedFile.value);
  }
  return formData;
};

const submit = async () => {
  if (isSaving.value) return;

  let fileErrorKey = '';
  if (selectedFile.value) {
    fileErrorKey = validatePdfFile(selectedFile.value);
  } else if (!isEdit.value) {
    fileErrorKey = 'required';
  }

  errors.title = form.title.trim() ? '' : t('CATALOGS.FORM.TITLE.REQUIRED');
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
      await CatalogsAPI.update(props.catalog.id, formData, onUploadProgress);
    } else {
      await CatalogsAPI.create(formData, onUploadProgress);
    }
    useAlert(t('CATALOGS.ALERTS.SAVED'));
    emit('saved');
  } catch (error) {
    useAlert(
      error?.response?.data?.message || t('CATALOGS.ALERTS.SAVE_FAILED')
    );
  } finally {
    isSaving.value = false;
  }
};

const currentFileLabel = computed(() => {
  if (selectedFile.value) return selectedFile.value.name;
  if (props.catalog?.filename) return props.catalog.filename;
  return '';
});

const currentFileSize = computed(() => {
  if (selectedFile.value) return formatBytes(selectedFile.value.size);
  if (props.catalog?.file_size) return formatBytes(props.catalog.file_size);
  return '';
});
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="
      isEdit ? $t('CATALOGS.FORM.EDIT_TITLE') : $t('CATALOGS.FORM.ADD_TITLE')
    "
    :confirm-button-label="$t('CATALOGS.FORM.SUBMIT')"
    :disable-confirm-button="isSaving"
    :disable-close="isSaving"
    :is-loading="isSaving"
    width="xl"
    @confirm="submit"
    @close="close"
  >
    <div class="flex flex-col gap-4">
      <Input
        v-model="form.title"
        :label="$t('CATALOGS.FORM.TITLE.LABEL')"
        :placeholder="$t('CATALOGS.FORM.TITLE.PLACEHOLDER')"
        :message="errors.title"
        :message-type="errors.title ? 'error' : 'info'"
        :disabled="isSaving"
        maxlength="255"
      />

      <Input
        v-model="form.category"
        :label="$t('CATALOGS.FORM.CATEGORY.LABEL')"
        :placeholder="$t('CATALOGS.FORM.CATEGORY.PLACEHOLDER')"
        :disabled="isSaving"
        maxlength="255"
      />

      <TextArea
        v-model="form.validityDescription"
        :label="$t('CATALOGS.FORM.VALIDITY.LABEL')"
        :placeholder="$t('CATALOGS.FORM.VALIDITY.PLACEHOLDER')"
        :disabled="isSaving"
        :max-length="5000"
      />

      <div class="flex flex-col gap-2">
        <label for="catalog-pdf-file" class="text-heading-3 text-n-slate-12">
          {{ $t('CATALOGS.FORM.FILE.LABEL') }}
        </label>
        <input
          id="catalog-pdf-file"
          ref="fileInputRef"
          type="file"
          accept=".pdf,application/pdf"
          :disabled="isSaving"
          class="sr-only"
          @change="selectFile"
        />
        <div
          class="flex items-center gap-3 p-3 border transition-colors rounded-xl"
          :class="errors.file ? 'border-n-ruby-8' : 'border-n-weak'"
        >
          <span
            class="flex items-center justify-center border rounded-lg size-10 shrink-0 border-n-weak bg-n-solid-1"
          >
            <Icon icon="i-lucide-file-text" class="size-5 text-n-slate-11" />
          </span>
          <div class="flex flex-col flex-1 min-w-0 gap-1">
            <span class="text-heading-3 truncate text-n-slate-12">
              {{ currentFileLabel || $t('CATALOGS.FORM.FILE.NONE') }}
            </span>
            <span class="text-label-small text-n-slate-11">
              {{ currentFileSize || $t('CATALOGS.FORM.FILE.HINT') }}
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
                ? $t('CATALOGS.FORM.FILE.REPLACE')
                : $t('CATALOGS.FORM.FILE.CHOOSE')
            "
            @click="fileInputRef.click()"
          />
          <Button
            v-if="selectedFile"
            type="button"
            ghost
            slate
            size="sm"
            icon="i-lucide-x"
            :aria-label="$t('CATALOGS.FORM.FILE.REMOVE')"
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
          {{ $t('CATALOGS.FORM.UPLOADING', { percent: uploadProgress }) }}
        </p>
        <progress
          :value="uploadProgress"
          max="100"
          :aria-label="$t('CATALOGS.FORM.FILE.LABEL')"
          class="h-1.5 w-full overflow-hidden border-0 rounded-full appearance-none bg-n-slate-3 [&::-webkit-progress-bar]:rounded-full [&::-webkit-progress-bar]:bg-n-slate-3 [&::-webkit-progress-value]:rounded-full [&::-webkit-progress-value]:bg-n-brand [&::-moz-progress-bar]:bg-n-brand"
        />
      </template>
    </div>
  </Dialog>
</template>
