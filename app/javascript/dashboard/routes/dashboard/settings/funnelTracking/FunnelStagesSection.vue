<script setup>
import { computed, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import {
  STAGE_COLOR_OPTIONS,
  STAGE_ROLES,
  STAGE_ROLE_BADGE_COLORS,
  getErrorMessage,
  resolveStageDotClass,
} from './helpers';

import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';
import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';

const props = defineProps({
  stages: {
    type: Array,
    default: () => [],
  },
  labels: {
    type: Array,
    default: () => [],
  },
  isLoading: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['refresh']);

defineOptions({
  name: 'FunnelStagesSection',
});

const { t } = useI18n();

const isFormOpen = ref(false);
const editingStageId = ref(null);
const confirmDeleteId = ref(null);
const isSaving = ref(false);
const isReordering = ref(false);
const deletingId = ref(null);
const nameError = ref('');

const form = reactive({
  name: '',
  slug: '',
  role: 'lead',
  color: STAGE_COLOR_OPTIONS[0].value,
  labelTitles: [],
  active: true,
});

const orderedStages = computed(() =>
  [...props.stages].sort((a, b) => (a.position ?? 0) - (b.position ?? 0))
);

const labelOptions = computed(() =>
  props.labels.map(label => ({
    value: label.title,
    label: label.title,
  }))
);

const roleLabelMap = computed(() => ({
  lead: t('FUNNEL_TRACKING.STAGES.ROLES.LEAD'),
  open_quote: t('FUNNEL_TRACKING.STAGES.ROLES.OPEN_QUOTE'),
  converted: t('FUNNEL_TRACKING.STAGES.ROLES.CONVERTED'),
  lost: t('FUNNEL_TRACKING.STAGES.ROLES.LOST'),
  other: t('FUNNEL_TRACKING.STAGES.ROLES.OTHER'),
}));

const colorLabelMap = computed(() => ({
  BLUE: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.BLUE'),
  TEAL: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.TEAL'),
  AMBER: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.AMBER'),
  RUBY: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.RUBY'),
  IRIS: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.IRIS'),
  VIOLET: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.VIOLET'),
  SLATE: t('FUNNEL_TRACKING.STAGES.FORM.COLOR_OPTIONS.SLATE'),
}));

const roleOptions = computed(() =>
  STAGE_ROLES.map(role => ({
    value: role,
    label: roleLabelMap.value[role],
  }))
);

const isEditing = computed(() => editingStageId.value !== null);

const roleLabel = role => roleLabelMap.value[role] || roleLabelMap.value.other;

const roleBadgeColor = role => STAGE_ROLE_BADGE_COLORS[role] || 'slate';

const resetForm = () => {
  form.name = '';
  form.slug = '';
  form.role = 'lead';
  form.color = STAGE_COLOR_OPTIONS[0].value;
  form.labelTitles = [];
  form.active = true;
  nameError.value = '';
};

const openCreateForm = () => {
  editingStageId.value = null;
  confirmDeleteId.value = null;
  resetForm();
  isFormOpen.value = true;
};

const openEditForm = stage => {
  editingStageId.value = stage.id;
  confirmDeleteId.value = null;
  form.name = stage.name || '';
  form.slug = stage.slug || '';
  form.role = STAGE_ROLES.includes(stage.role) ? stage.role : 'other';
  form.color = stage.color || STAGE_COLOR_OPTIONS[0].value;
  form.labelTitles = Array.isArray(stage.label_titles)
    ? [...stage.label_titles]
    : [];
  form.active = stage.active !== false;
  nameError.value = '';
  isFormOpen.value = true;
};

const closeForm = () => {
  if (isSaving.value) return;
  isFormOpen.value = false;
  editingStageId.value = null;
  resetForm();
};

watch(
  () => form.name,
  value => {
    if (value.trim()) nameError.value = '';
  }
);

const buildPayload = () => {
  const payload = {
    name: form.name.trim(),
    role: form.role,
    color: form.color,
    label_titles: [...form.labelTitles],
    active: form.active,
  };
  const trimmedSlug = form.slug.trim();
  if (trimmedSlug) {
    payload.slug = trimmedSlug;
  }
  return payload;
};

const submitForm = async () => {
  if (isSaving.value) return;
  if (!form.name.trim()) {
    nameError.value = t('FUNNEL_TRACKING.STAGES.FORM.NAME_REQUIRED');
    return;
  }

  isSaving.value = true;
  try {
    const payload = buildPayload();
    if (isEditing.value) {
      await psrFunnelTrackingAPI.updateStage(editingStageId.value, payload);
      useAlert(t('FUNNEL_TRACKING.STAGES.ALERTS.UPDATED'));
    } else {
      await psrFunnelTrackingAPI.createStage(payload);
      useAlert(t('FUNNEL_TRACKING.STAGES.ALERTS.CREATED'));
    }
    isFormOpen.value = false;
    editingStageId.value = null;
    resetForm();
    emit('refresh');
  } catch (error) {
    useAlert(
      getErrorMessage(error, t('FUNNEL_TRACKING.STAGES.ALERTS.SAVE_ERROR'))
    );
  } finally {
    isSaving.value = false;
  }
};

const moveStage = async (index, direction) => {
  const targetIndex = index + direction;
  if (
    isReordering.value ||
    targetIndex < 0 ||
    targetIndex >= orderedStages.value.length
  ) {
    return;
  }

  const reordered = [...orderedStages.value];
  const [moved] = reordered.splice(index, 1);
  reordered.splice(targetIndex, 0, moved);

  isReordering.value = true;
  try {
    await psrFunnelTrackingAPI.reorderStages(reordered.map(item => item.id));
    useAlert(t('FUNNEL_TRACKING.STAGES.ALERTS.REORDERED'));
    emit('refresh');
  } catch (error) {
    useAlert(
      getErrorMessage(error, t('FUNNEL_TRACKING.STAGES.ALERTS.REORDER_ERROR'))
    );
  } finally {
    isReordering.value = false;
  }
};

const requestDelete = stageId => {
  confirmDeleteId.value = stageId;
};

const cancelDelete = () => {
  confirmDeleteId.value = null;
};

const confirmDelete = async stageId => {
  if (deletingId.value) return;
  deletingId.value = stageId;
  try {
    await psrFunnelTrackingAPI.deleteStage(stageId);
    confirmDeleteId.value = null;
    useAlert(t('FUNNEL_TRACKING.STAGES.ALERTS.DELETED'));
    emit('refresh');
  } catch (error) {
    useAlert(
      getErrorMessage(error, t('FUNNEL_TRACKING.STAGES.ALERTS.DELETE_ERROR'))
    );
  } finally {
    deletingId.value = null;
  }
};
</script>

<template>
  <section class="flex flex-col w-full gap-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-col gap-1 min-w-0">
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('FUNNEL_TRACKING.STAGES.TITLE') }}
        </h2>
        <p class="m-0 text-body-main text-n-slate-11">
          {{ t('FUNNEL_TRACKING.STAGES.DESCRIPTION') }}
        </p>
      </div>
      <Button
        icon="i-lucide-plus"
        size="sm"
        data-test="add-stage-btn"
        :label="t('FUNNEL_TRACKING.STAGES.ADD_BTN')"
        :disabled="isLoading"
        @click="openCreateForm"
      />
    </div>

    <form
      v-if="isFormOpen"
      data-test="stage-form"
      class="flex flex-col gap-4 p-4 rounded-xl border border-n-weak bg-n-alpha-1"
      @submit.prevent="submitForm"
    >
      <div class="flex items-center justify-between gap-2">
        <h3 class="m-0 text-sm font-semibold text-n-slate-12">
          {{
            isEditing
              ? t('FUNNEL_TRACKING.STAGES.FORM.EDIT_TITLE')
              : t('FUNNEL_TRACKING.STAGES.FORM.CREATE_TITLE')
          }}
        </h3>
        <Button
          variant="ghost"
          color="slate"
          size="xs"
          icon="i-lucide-x"
          type="button"
          :aria-label="t('FUNNEL_TRACKING.STAGES.FORM.CANCEL')"
          @click="closeForm"
        />
      </div>

      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <Input
          v-model="form.name"
          data-test="stage-name-input"
          :label="t('FUNNEL_TRACKING.STAGES.FORM.NAME_LABEL')"
          :placeholder="t('FUNNEL_TRACKING.STAGES.FORM.NAME_PLACEHOLDER')"
          :message="nameError"
          :message-type="nameError ? 'error' : 'info'"
        />
        <Input
          v-model="form.slug"
          data-test="stage-slug-input"
          :label="t('FUNNEL_TRACKING.STAGES.FORM.SLUG_LABEL')"
          :placeholder="t('FUNNEL_TRACKING.STAGES.FORM.SLUG_PLACEHOLDER')"
        />
      </div>

      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <div class="flex flex-col gap-1.5">
          <span class="text-sm font-medium text-n-slate-12">
            {{ t('FUNNEL_TRACKING.STAGES.FORM.ROLE_LABEL') }}
          </span>
          <Select
            v-model="form.role"
            data-test="stage-role-select"
            :options="roleOptions"
            :aria-label="t('FUNNEL_TRACKING.STAGES.FORM.ROLE_LABEL')"
          />
        </div>

        <div class="flex flex-col gap-1.5">
          <span class="text-sm font-medium text-n-slate-12">
            {{ t('FUNNEL_TRACKING.STAGES.FORM.COLOR_LABEL') }}
          </span>
          <div class="flex flex-wrap items-center gap-2 py-1">
            <button
              v-for="colorOption in STAGE_COLOR_OPTIONS"
              :key="colorOption.value"
              type="button"
              :data-test="`stage-color-${colorOption.key.toLowerCase()}`"
              :aria-label="colorLabelMap[colorOption.key]"
              :aria-pressed="
                form.color.toLowerCase() === colorOption.value.toLowerCase()
              "
              class="size-6 rounded-full transition-transform focus:outline-none"
              :class="[
                colorOption.dotClass,
                form.color.toLowerCase() === colorOption.value.toLowerCase()
                  ? 'ring-2 ring-offset-2 ring-n-brand scale-110'
                  : 'opacity-80 hover:opacity-100',
              ]"
              @click="form.color = colorOption.value"
            />
          </div>
        </div>
      </div>

      <div class="flex flex-col gap-1.5">
        <span class="text-sm font-medium text-n-slate-12">
          {{ t('FUNNEL_TRACKING.STAGES.FORM.LABELS_LABEL') }}
        </span>
        <TagMultiSelectComboBox
          v-model="form.labelTitles"
          :options="labelOptions"
          :placeholder="t('FUNNEL_TRACKING.STAGES.FORM.LABELS_PLACEHOLDER')"
          :search-placeholder="t('FUNNEL_TRACKING.STAGES.FORM.LABELS_SEARCH')"
          :empty-state="t('FUNNEL_TRACKING.STAGES.FORM.LABELS_EMPTY')"
        />
      </div>

      <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
        <label class="flex items-center gap-2 cursor-pointer">
          <Switch v-model="form.active" data-test="stage-active-switch" />
          <span class="text-sm text-n-slate-12">
            {{ t('FUNNEL_TRACKING.STAGES.FORM.ACTIVE_LABEL') }}
          </span>
        </label>

        <div class="flex items-center gap-2">
          <Button
            variant="faded"
            color="slate"
            size="sm"
            type="button"
            :label="t('FUNNEL_TRACKING.STAGES.FORM.CANCEL')"
            :disabled="isSaving"
            @click="closeForm"
          />
          <Button
            type="submit"
            size="sm"
            data-test="stage-submit-btn"
            :is-loading="isSaving"
            :label="
              isEditing
                ? t('FUNNEL_TRACKING.STAGES.FORM.SAVE')
                : t('FUNNEL_TRACKING.STAGES.FORM.CREATE')
            "
          />
        </div>
      </div>
    </form>

    <div
      v-if="!orderedStages.length"
      data-test="stages-empty"
      class="flex items-center justify-center py-12 px-4 rounded-xl border border-dashed border-n-weak text-sm text-n-slate-11"
    >
      {{ t('FUNNEL_TRACKING.STAGES.EMPTY') }}
    </div>

    <ul v-else class="flex flex-col p-0 m-0 list-none gap-3">
      <li
        v-for="(stage, index) in orderedStages"
        :key="stage.id"
        :data-test="`stage-card-${stage.id}`"
        class="flex flex-col gap-3 p-4 rounded-xl border border-n-weak bg-n-solid-1"
      >
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div class="flex items-start gap-3 min-w-0">
            <span
              class="mt-1.5 size-3 rounded-full shrink-0"
              :class="resolveStageDotClass(stage.color)"
              aria-hidden="true"
            />
            <div class="flex flex-col gap-1.5 min-w-0">
              <div class="flex flex-wrap items-center gap-2">
                <span class="text-sm font-semibold text-n-slate-12">
                  {{ stage.name }}
                </span>
                <NextLabel
                  compact
                  :label="roleLabel(stage.role)"
                  :color="roleBadgeColor(stage.role)"
                />
                <NextLabel
                  compact
                  :label="
                    stage.active !== false
                      ? t('FUNNEL_TRACKING.STATUS.ACTIVE')
                      : t('FUNNEL_TRACKING.STATUS.INACTIVE')
                  "
                  :color="stage.active !== false ? 'teal' : 'slate'"
                />
              </div>

              <div
                v-if="stage.label_titles?.length"
                class="flex flex-wrap items-center gap-1.5"
              >
                <NextLabel
                  v-for="title in stage.label_titles"
                  :key="title"
                  compact
                  color="slate"
                  :label="title"
                />
              </div>
              <span v-else class="text-xs text-n-slate-10">
                {{ t('FUNNEL_TRACKING.STAGES.NO_LABELS') }}
              </span>
            </div>
          </div>

          <div class="flex items-center gap-1 shrink-0">
            <Button
              variant="ghost"
              color="slate"
              size="xs"
              icon="i-lucide-arrow-up"
              :data-test="`move-up-${stage.id}`"
              :aria-label="t('FUNNEL_TRACKING.STAGES.MOVE_UP')"
              :disabled="index === 0 || isReordering"
              @click="moveStage(index, -1)"
            />
            <Button
              variant="ghost"
              color="slate"
              size="xs"
              icon="i-lucide-arrow-down"
              :data-test="`move-down-${stage.id}`"
              :aria-label="t('FUNNEL_TRACKING.STAGES.MOVE_DOWN')"
              :disabled="index === orderedStages.length - 1 || isReordering"
              @click="moveStage(index, 1)"
            />
            <Button
              variant="ghost"
              color="slate"
              size="xs"
              icon="i-lucide-pencil"
              :data-test="`edit-stage-${stage.id}`"
              :aria-label="t('FUNNEL_TRACKING.STAGES.EDIT')"
              @click="openEditForm(stage)"
            />
            <Button
              variant="ghost"
              color="ruby"
              size="xs"
              icon="i-lucide-trash-2"
              :data-test="`delete-stage-${stage.id}`"
              :aria-label="t('FUNNEL_TRACKING.STAGES.DELETE')"
              @click="requestDelete(stage.id)"
            />
          </div>
        </div>

        <div
          v-if="confirmDeleteId === stage.id"
          data-test="stage-delete-confirm"
          class="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-n-weak"
        >
          <span class="text-xs font-medium text-n-ruby-11">
            {{
              t('FUNNEL_TRACKING.STAGES.CONFIRM_DELETE', { name: stage.name })
            }}
          </span>
          <div class="flex items-center gap-2">
            <Button
              variant="faded"
              color="slate"
              size="xs"
              :label="t('FUNNEL_TRACKING.STAGES.CONFIRM_NO')"
              @click="cancelDelete"
            />
            <Button
              color="ruby"
              size="xs"
              data-test="confirm-delete-stage"
              :is-loading="deletingId === stage.id"
              :label="t('FUNNEL_TRACKING.STAGES.CONFIRM_YES')"
              @click="confirmDelete(stage.id)"
            />
          </div>
        </div>
      </li>
    </ul>
  </section>
</template>
