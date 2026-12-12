<script setup>
import { computed, reactive, ref, watch } from 'vue';
import { useStore } from 'vuex';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useKeyboardEvents } from 'dashboard/composables/useKeyboardEvents';
import {
  STAGE_COLOR_OPTIONS,
  STAGE_ROLES,
  STAGE_ROLE_BADGE_COLORS,
  resolveStageDotClass,
} from 'dashboard/routes/dashboard/settings/funnelTracking/helpers';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: false,
  },
  stages: {
    type: Array,
    default: () => [],
  },
  isSaving: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['close', 'updated']);

const store = useStore();
const { t } = useI18n();

const isFormOpen = ref(false);
const editingStageId = ref(null);
const confirmDeleteId = ref(null);
const deletingId = ref(null);
const isReordering = ref(false);
const nameError = ref('');
const serverError = ref('');

const form = reactive({
  name: '',
  slug: '',
  role: 'lead',
  color: STAGE_COLOR_OPTIONS[0].value,
  active: true,
});

const orderedStages = computed(() =>
  [...props.stages].sort((a, b) => (a.position ?? 0) - (b.position ?? 0))
);

const isEditing = computed(() => editingStageId.value !== null);

const roleLabelMap = computed(() => ({
  lead: t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLES.LEAD'),
  open_quote: t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLES.OPEN_QUOTE'),
  converted: t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLES.CONVERTED'),
  lost: t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLES.LOST'),
  other: t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLES.OTHER'),
}));

const roleOptions = computed(() =>
  STAGE_ROLES.map(role => ({
    value: role,
    label: roleLabelMap.value[role],
  }))
);

const roleBadgeColor = role => STAGE_ROLE_BADGE_COLORS[role] || 'slate';

const extractErrorMessage = (error, fallback) => {
  const data = error?.response?.data;
  if (typeof data?.message === 'string' && data.message) return data.message;
  if (typeof data?.error === 'string' && data.error) return data.error;
  if (Array.isArray(data?.errors) && data.errors.length) {
    return data.errors.join(', ');
  }
  if (typeof error?.message === 'string' && error.message && !error.response) {
    return error.message;
  }
  return fallback;
};

const resetForm = () => {
  form.name = '';
  form.slug = '';
  form.role = 'lead';
  form.color = STAGE_COLOR_OPTIONS[0].value;
  form.active = true;
  nameError.value = '';
  serverError.value = '';
};

const closeModal = () => {
  if (props.isSaving || deletingId.value || isReordering.value) return;
  isFormOpen.value = false;
  editingStageId.value = null;
  confirmDeleteId.value = null;
  resetForm();
  emit('close');
};

useKeyboardEvents({
  Escape: {
    action: () => {
      if (props.show) closeModal();
    },
    allowOnFocusedInput: true,
  },
});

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
  form.active = stage.active !== false;
  nameError.value = '';
  serverError.value = '';
  isFormOpen.value = true;
};

const closeForm = () => {
  if (props.isSaving) return;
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

watch(
  () => props.show,
  visible => {
    if (!visible) {
      isFormOpen.value = false;
      editingStageId.value = null;
      confirmDeleteId.value = null;
      resetForm();
    }
  }
);

const buildPayload = () => {
  const payload = {
    name: form.name.trim(),
    role: form.role,
    color: form.color,
    active: form.active,
  };
  const trimmedSlug = form.slug.trim();
  if (trimmedSlug) {
    payload.slug = trimmedSlug;
  }
  return payload;
};

const submitForm = async () => {
  if (props.isSaving) return;
  serverError.value = '';

  if (!form.name.trim()) {
    nameError.value = t('COMMERCIAL_KANBAN.STAGE_MANAGER.NAME_LABEL');
    return;
  }

  try {
    const payload = buildPayload();
    if (isEditing.value) {
      await store.dispatch('commercialKanban/updateStage', {
        id: editingStageId.value,
        ...payload,
      });
    } else {
      await store.dispatch('commercialKanban/createStage', payload);
    }
    isFormOpen.value = false;
    editingStageId.value = null;
    resetForm();
    emit('updated');
  } catch (error) {
    const msg = extractErrorMessage(
      error,
      t('COMMERCIAL_KANBAN.STAGE_MANAGER.SAVE_ERROR')
    );
    serverError.value = msg;
    useAlert(msg);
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
  serverError.value = '';
  try {
    await store.dispatch(
      'commercialKanban/reorderStages',
      reordered.map(stage => stage.id)
    );
    emit('updated');
  } catch (error) {
    const msg = extractErrorMessage(
      error,
      t('COMMERCIAL_KANBAN.STAGE_MANAGER.REORDER_ERROR')
    );
    serverError.value = msg;
    useAlert(msg);
  } finally {
    isReordering.value = false;
  }
};

const requestDelete = stageId => {
  serverError.value = '';
  confirmDeleteId.value = stageId;
};

const cancelDelete = () => {
  confirmDeleteId.value = null;
};

const deactivateInstead = async stage => {
  if (deletingId.value || props.isSaving) return;
  serverError.value = '';
  try {
    await store.dispatch('commercialKanban/updateStage', {
      id: stage.id,
      active: false,
    });
    confirmDeleteId.value = null;
    emit('updated');
  } catch (error) {
    const msg = extractErrorMessage(
      error,
      t('COMMERCIAL_KANBAN.STAGE_MANAGER.SAVE_ERROR')
    );
    serverError.value = msg;
    useAlert(msg);
  }
};

const confirmDelete = async stageId => {
  if (deletingId.value) return;
  deletingId.value = stageId;
  serverError.value = '';
  try {
    await store.dispatch('commercialKanban/deleteStage', stageId);
    confirmDeleteId.value = null;
    emit('updated');
  } catch (error) {
    const msg = extractErrorMessage(
      error,
      t('COMMERCIAL_KANBAN.STAGE_MANAGER.DELETE_ERROR')
    );
    serverError.value = msg;
    useAlert(msg);
  } finally {
    deletingId.value = null;
  }
};
</script>

<template>
  <Teleport to="body">
    <div
      v-if="show"
      data-testid="stages-manager-modal"
      role="dialog"
      aria-modal="true"
      :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.TITLE')"
      class="fixed inset-0 z-50 flex items-center justify-center p-4 bg-n-alpha-black1 backdrop-blur-[4px]"
      @click.self="closeModal"
    >
      <div
        class="w-full max-w-2xl max-h-[88vh] flex flex-col rounded-2xl border border-n-weak bg-n-solid-2 shadow-xl overflow-hidden"
        @click.stop
      >
        <!-- Header -->
        <div
          class="flex items-center justify-between gap-3 px-5 py-4 border-b border-n-weak"
        >
          <h2 class="m-0 text-base font-semibold text-n-slate-12">
            {{ t('COMMERCIAL_KANBAN.STAGE_MANAGER.TITLE') }}
          </h2>
          <div class="flex items-center gap-2">
            <Button
              v-if="!isFormOpen"
              icon="i-lucide-plus"
              size="sm"
              data-testid="stage-manager-add-btn"
              :label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.CREATE_TITLE')"
              @click="openCreateForm"
            />
            <Button
              variant="ghost"
              color="slate"
              size="xs"
              icon="i-lucide-x"
              data-testid="stage-manager-close-btn"
              :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.CANCEL')"
              @click="closeModal"
            />
          </div>
        </div>

        <!-- Body -->
        <div class="flex-1 overflow-y-auto p-5 space-y-4">
          <div
            v-if="serverError"
            data-testid="stage-manager-error"
            class="rounded-xl border border-n-ruby-6 bg-n-ruby-3 px-3.5 py-2.5 text-xs font-medium text-n-ruby-11"
          >
            {{ serverError }}
          </div>

          <!-- Create / Edit Form -->
          <form
            v-if="isFormOpen"
            data-testid="stage-manager-form"
            class="flex flex-col gap-4 p-4 rounded-xl border border-n-weak bg-n-solid-1"
            @submit.prevent="submitForm"
          >
            <div class="flex items-center justify-between gap-2">
              <h3 class="m-0 text-sm font-semibold text-n-slate-12">
                {{
                  isEditing
                    ? t('COMMERCIAL_KANBAN.STAGE_MANAGER.EDIT_TITLE')
                    : t('COMMERCIAL_KANBAN.STAGE_MANAGER.CREATE_TITLE')
                }}
              </h3>
              <Button
                variant="ghost"
                color="slate"
                size="xs"
                icon="i-lucide-x"
                type="button"
                :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.CANCEL')"
                @click="closeForm"
              />
            </div>

            <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <Input
                v-model="form.name"
                data-testid="stage-name-input"
                :label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.NAME_LABEL')"
                :placeholder="
                  t('COMMERCIAL_KANBAN.STAGE_MANAGER.NAME_PLACEHOLDER')
                "
                :message="nameError"
                :message-type="nameError ? 'error' : 'info'"
              />
              <Input
                v-model="form.slug"
                data-testid="stage-slug-input"
                :label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.SLUG_LABEL')"
                :placeholder="
                  t('COMMERCIAL_KANBAN.STAGE_MANAGER.SLUG_PLACEHOLDER')
                "
              />
            </div>

            <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
              <div class="flex flex-col gap-1.5">
                <span class="text-sm font-medium text-n-slate-12">
                  {{ t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLE_LABEL') }}
                </span>
                <Select
                  v-model="form.role"
                  data-testid="stage-role-select"
                  :options="roleOptions"
                  :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.ROLE_LABEL')"
                />
              </div>

              <div class="flex flex-col gap-1.5">
                <span class="text-sm font-medium text-n-slate-12">
                  {{ t('COMMERCIAL_KANBAN.STAGE_MANAGER.COLOR_LABEL') }}
                </span>
                <div class="flex flex-wrap items-center gap-2 py-1">
                  <button
                    v-for="colorOption in STAGE_COLOR_OPTIONS"
                    :key="colorOption.value"
                    type="button"
                    :data-testid="`stage-color-${colorOption.key.toLowerCase()}`"
                    :aria-label="colorOption.key"
                    :aria-pressed="
                      form.color.toLowerCase() ===
                      colorOption.value.toLowerCase()
                    "
                    class="size-6 rounded-full transition-transform focus:outline-none"
                    :class="[
                      colorOption.dotClass,
                      form.color.toLowerCase() ===
                      colorOption.value.toLowerCase()
                        ? 'ring-2 ring-offset-2 ring-n-brand scale-110'
                        : 'opacity-80 hover:opacity-100',
                    ]"
                    @click="form.color = colorOption.value"
                  />
                </div>
              </div>
            </div>

            <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
              <label class="flex items-center gap-2 cursor-pointer">
                <Switch
                  v-model="form.active"
                  data-testid="stage-active-switch"
                />
                <span class="text-sm text-n-slate-12">
                  {{ t('COMMERCIAL_KANBAN.STAGE_MANAGER.ACTIVE_LABEL') }}
                </span>
              </label>

              <div class="flex items-center gap-2">
                <Button
                  variant="faded"
                  color="slate"
                  size="sm"
                  type="button"
                  :label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.CANCEL')"
                  :disabled="isSaving"
                  @click="closeForm"
                />
                <Button
                  type="submit"
                  size="sm"
                  data-testid="stage-submit-btn"
                  :is-loading="isSaving"
                  :label="
                    isEditing
                      ? t('COMMERCIAL_KANBAN.STAGE_MANAGER.SAVE')
                      : t('COMMERCIAL_KANBAN.STAGE_MANAGER.CREATE')
                  "
                />
              </div>
            </div>
          </form>

          <!-- Stages list -->
          <ul class="flex flex-col p-0 m-0 list-none gap-2.5">
            <li
              v-for="(stage, index) in orderedStages"
              :key="stage.id"
              :data-testid="`stage-manager-row-${stage.id}`"
              class="flex flex-col gap-3 p-3.5 rounded-xl border border-n-weak bg-n-solid-1"
            >
              <div class="flex flex-wrap items-center justify-between gap-3">
                <div class="flex items-center gap-2.5 min-w-0">
                  <span
                    class="size-3 rounded-full shrink-0"
                    :class="resolveStageDotClass(stage.color)"
                    aria-hidden="true"
                  />
                  <div class="flex flex-wrap items-center gap-2 min-w-0">
                    <span class="text-sm font-semibold text-n-slate-12">
                      {{ stage.name }}
                    </span>
                    <span class="text-xs font-mono text-n-slate-10">
                      {{ stage.slug }}
                    </span>
                    <NextLabel
                      compact
                      :label="roleLabelMap[stage.role] || roleLabelMap.other"
                      :color="roleBadgeColor(stage.role)"
                    />
                    <NextLabel
                      v-if="stage.active === false"
                      compact
                      color="slate"
                      :label="
                        t('COMMERCIAL_KANBAN.STAGE_MANAGER.INACTIVE_BADGE')
                      "
                    />
                  </div>
                </div>

                <div class="flex items-center gap-1 shrink-0">
                  <Button
                    variant="ghost"
                    color="slate"
                    size="xs"
                    icon="i-lucide-arrow-up"
                    :data-testid="`move-up-${stage.id}`"
                    :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.MOVE_UP')"
                    :disabled="index === 0 || isReordering"
                    @click="moveStage(index, -1)"
                  />
                  <Button
                    variant="ghost"
                    color="slate"
                    size="xs"
                    icon="i-lucide-arrow-down"
                    :data-testid="`move-down-${stage.id}`"
                    :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.MOVE_DOWN')"
                    :disabled="
                      index === orderedStages.length - 1 || isReordering
                    "
                    @click="moveStage(index, 1)"
                  />
                  <Button
                    variant="ghost"
                    color="slate"
                    size="xs"
                    icon="i-lucide-pencil"
                    :data-testid="`edit-stage-${stage.id}`"
                    :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.EDIT')"
                    @click="openEditForm(stage)"
                  />
                  <Button
                    variant="ghost"
                    color="ruby"
                    size="xs"
                    icon="i-lucide-trash-2"
                    :data-testid="`delete-stage-${stage.id}`"
                    :aria-label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.DELETE')"
                    @click="requestDelete(stage.id)"
                  />
                </div>
              </div>

              <!-- Delete confirmation with explicit transition history warning & deactivation alternative -->
              <div
                v-if="confirmDeleteId === stage.id"
                data-testid="stage-delete-confirm"
                class="flex flex-col gap-2.5 p-3 rounded-lg border border-n-ruby-6 bg-n-ruby-2/50"
              >
                <div class="flex flex-col gap-1">
                  <span class="text-xs font-semibold text-n-ruby-11">
                    {{
                      t(
                        'COMMERCIAL_KANBAN.STAGE_MANAGER.DELETE_CONFIRM_TITLE',
                        {
                          name: stage.name,
                        }
                      )
                    }}
                  </span>
                  <p class="m-0 text-xs text-n-slate-11">
                    {{
                      t(
                        'COMMERCIAL_KANBAN.STAGE_MANAGER.DELETE_CONFIRM_DESCRIPTION'
                      )
                    }}
                  </p>
                </div>

                <div class="flex flex-wrap items-center justify-end gap-2">
                  <Button
                    variant="faded"
                    color="slate"
                    size="xs"
                    :label="t('COMMERCIAL_KANBAN.STAGE_MANAGER.CANCEL')"
                    @click="cancelDelete"
                  />
                  <Button
                    v-if="stage.active !== false"
                    variant="faded"
                    color="amber"
                    size="xs"
                    data-testid="deactivate-stage-alternative"
                    :label="
                      t(
                        'COMMERCIAL_KANBAN.STAGE_MANAGER.DEACTIVATE_ALTERNATIVE'
                      )
                    "
                    @click="deactivateInstead(stage)"
                  />
                  <Button
                    color="ruby"
                    size="xs"
                    data-testid="confirm-delete-stage"
                    :is-loading="deletingId === stage.id"
                    :label="
                      t('COMMERCIAL_KANBAN.STAGE_MANAGER.DELETE_CONFIRM_BUTTON')
                    "
                    @click="confirmDelete(stage.id)"
                  />
                </div>
              </div>
            </li>
          </ul>
        </div>
      </div>
    </div>
  </Teleport>
</template>
