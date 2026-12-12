<script setup>
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'dashboard/composables/store';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';

import Button from 'dashboard/components-next/button/Button.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
});

const { t, locale } = useI18n();
const store = useStore();

const toDateTimeLocalValue = dateInput => {
  const date = dateInput instanceof Date ? dateInput : new Date(dateInput);
  if (Number.isNaN(date.getTime())) return '';
  const pad = n => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(
    date.getDate()
  )}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
};

const defaultDueAtValue = () =>
  toDateTimeLocalValue(new Date(Date.now() + 60 * 60 * 1000));

const showCreateForm = ref(false);
const showAllScope = ref(false);
const loadError = ref('');
const actionError = ref('');

const newTitle = ref('');
const newDescription = ref('');
const newDueAt = ref(defaultDueAtValue());

const editingTaskId = ref(null);
const editTitle = ref('');
const editDescription = ref('');
const editDueAt = ref('');

const isAdmin = computed(
  () => store?.getters?.getCurrentRole === 'administrator'
);

const tasks = computed(
  () =>
    store?.getters?.['salesTasks/getConversationTasks']?.(
      props.conversationId
    ) || []
);

const uiFlags = computed(() => store?.getters?.['salesTasks/getUIFlags'] || {});

const isLoading = computed(() => Boolean(uiFlags.value.isFetchingConversation));
const isSubmitting = computed(
  () =>
    Boolean(uiFlags.value.isCreating) ||
    Boolean(uiFlags.value.isUpdating) ||
    Boolean(uiFlags.value.isDeleting)
);

const fetchParams = computed(() =>
  isAdmin.value && showAllScope.value ? { scope: 'all' } : {}
);

const fetchTasks = async () => {
  if (!props.conversationId || !store?.dispatch) return;
  loadError.value = '';
  try {
    await store.dispatch('salesTasks/fetchConversationTasks', {
      conversationId: props.conversationId,
      params: fetchParams.value,
    });
  } catch {
    loadError.value = t('SALES_TASKS.ERRORS.LOAD');
  }
};

const applyPreset = presetKey => {
  const date = new Date();
  if (presetKey === 'in_1_hour') {
    date.setHours(date.getHours() + 1);
  } else if (presetKey === 'today_17h') {
    date.setHours(17, 0, 0, 0);
  } else if (presetKey === 'tomorrow_9h') {
    date.setDate(date.getDate() + 1);
    date.setHours(9, 0, 0, 0);
  } else if (presetKey === 'in_3_days') {
    date.setDate(date.getDate() + 3);
    date.setHours(9, 0, 0, 0);
  }
  newDueAt.value = toDateTimeLocalValue(date);
};

const resetCreateForm = () => {
  newTitle.value = '';
  newDescription.value = '';
  newDueAt.value = defaultDueAtValue();
  showCreateForm.value = false;
};

const handleCreate = async () => {
  const title = newTitle.value.trim();
  const parsedDue = new Date(newDueAt.value);
  if (!title || Number.isNaN(parsedDue.getTime())) return;

  actionError.value = '';
  try {
    await store.dispatch('salesTasks/createConversationTask', {
      conversationId: props.conversationId,
      title,
      description: newDescription.value.trim() || null,
      due_at: parsedDue.toISOString(),
    });
    resetCreateForm();
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.CREATE');
  }
};

const startEdit = task => {
  editingTaskId.value = task.id;
  editTitle.value = task.title || '';
  editDescription.value = task.description || '';
  editDueAt.value = toDateTimeLocalValue(task.due_at);
  actionError.value = '';
};

const cancelEdit = () => {
  editingTaskId.value = null;
  editTitle.value = '';
  editDescription.value = '';
  editDueAt.value = '';
};

const handleUpdate = async taskId => {
  const title = editTitle.value.trim();
  const parsedDue = new Date(editDueAt.value);
  if (!title || Number.isNaN(parsedDue.getTime())) return;

  actionError.value = '';
  try {
    await store.dispatch('salesTasks/updateConversationTask', {
      conversationId: props.conversationId,
      taskId,
      title,
      description: editDescription.value.trim() || null,
      due_at: parsedDue.toISOString(),
    });
    cancelEdit();
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.UPDATE');
  }
};

const toggleComplete = async task => {
  actionError.value = '';
  const action =
    task.status === 'completed'
      ? 'salesTasks/reopenConversationTask'
      : 'salesTasks/completeConversationTask';
  try {
    await store.dispatch(action, {
      conversationId: props.conversationId,
      taskId: task.id,
    });
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.UPDATE');
  }
};

const handleDelete = async taskId => {
  actionError.value = '';
  try {
    await store.dispatch('salesTasks/deleteConversationTask', {
      conversationId: props.conversationId,
      taskId,
    });
    if (editingTaskId.value === taskId) {
      cancelEdit();
    }
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.DELETE');
  }
};

const toggleScope = () => {
  showAllScope.value = !showAllScope.value;
  fetchTasks();
};

const isOverdue = task =>
  task.status !== 'completed' &&
  (Boolean(task.is_overdue) || task.bucket === 'overdue');

const formatDueAt = iso => {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  const resolvedLocale = locale.value === 'pt_BR' ? 'pt-BR' : locale.value;
  return new Intl.DateTimeFormat(resolvedLocale || 'pt-BR', {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  }).format(date);
};

const onSalesTaskDueNotification = () => {
  fetchTasks();
};

watch(
  () => props.conversationId,
  () => {
    cancelEdit();
    fetchTasks();
  },
  { immediate: true }
);

onMounted(() => {
  emitter.on(
    BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION,
    onSalesTaskDueNotification
  );
});

onUnmounted(() => {
  emitter.off(
    BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION,
    onSalesTaskDueNotification
  );
});
</script>

<template>
  <div class="flex flex-col gap-3 p-3 text-sm text-n-slate-12">
    <div class="flex items-center justify-between gap-2">
      <div class="flex items-center gap-1.5">
        <button
          v-if="isAdmin"
          type="button"
          class="inline-flex items-center gap-1 rounded-md border border-n-weak bg-n-alpha-1 px-2 py-1 text-[11px] font-medium text-n-slate-11 hover:bg-n-alpha-2"
          data-test="toggle-scope"
          @click="toggleScope"
        >
          <Icon icon="i-lucide-users" class="size-3" />
          <span>
            {{
              showAllScope
                ? t('SALES_TASKS.BADGES.SCOPE_ALL')
                : t('SALES_TASKS.BADGES.SCOPE_MINE')
            }}
          </span>
        </button>
      </div>
      <Button
        type="button"
        size="xs"
        variant="faded"
        color="blue"
        icon="i-lucide-plus"
        :label="t('SALES_TASKS.NEW_TASK')"
        data-test="toggle-create-task"
        @click="showCreateForm = !showCreateForm"
      />
    </div>

    <form
      v-if="showCreateForm"
      class="flex flex-col gap-2 rounded-lg border border-n-weak bg-n-alpha-1 p-2.5"
      data-test="create-task-form"
      @submit.prevent="handleCreate"
    >
      <div class="flex flex-col gap-1">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('SALES_TASKS.TITLE_LABEL') }}
        </label>
        <input
          v-model="newTitle"
          type="text"
          required
          maxlength="255"
          :placeholder="t('SALES_TASKS.TITLE_PLACEHOLDER')"
          class="!m-0 h-8 rounded-md border border-n-weak bg-n-solid-1 px-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
          data-test="new-task-title"
        />
      </div>

      <div class="flex flex-col gap-1">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('SALES_TASKS.DUE_AT_LABEL') }}
        </label>
        <input
          v-model="newDueAt"
          type="datetime-local"
          required
          class="!m-0 h-8 rounded-md border border-n-weak bg-n-solid-1 px-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
          data-test="new-task-due-at"
        />
        <div class="flex flex-wrap gap-1 pt-0.5">
          <button
            type="button"
            class="rounded border border-n-weak bg-n-solid-2 px-1.5 py-0.5 text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
            data-test="preset-in-1-hour"
            @click="applyPreset('in_1_hour')"
          >
            {{ t('SALES_TASKS.PRESETS.IN_1_HOUR') }}
          </button>
          <button
            type="button"
            class="rounded border border-n-weak bg-n-solid-2 px-1.5 py-0.5 text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
            data-test="preset-today-17h"
            @click="applyPreset('today_17h')"
          >
            {{ t('SALES_TASKS.PRESETS.TODAY_17H') }}
          </button>
          <button
            type="button"
            class="rounded border border-n-weak bg-n-solid-2 px-1.5 py-0.5 text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
            data-test="preset-tomorrow-9h"
            @click="applyPreset('tomorrow_9h')"
          >
            {{ t('SALES_TASKS.PRESETS.TOMORROW_9H') }}
          </button>
          <button
            type="button"
            class="rounded border border-n-weak bg-n-solid-2 px-1.5 py-0.5 text-[11px] text-n-slate-11 hover:bg-n-alpha-2"
            data-test="preset-in-3-days"
            @click="applyPreset('in_3_days')"
          >
            {{ t('SALES_TASKS.PRESETS.IN_3_DAYS') }}
          </button>
        </div>
      </div>

      <div class="flex flex-col gap-1">
        <label class="text-xs font-medium text-n-slate-11">
          {{ t('SALES_TASKS.DESCRIPTION_LABEL') }}
        </label>
        <textarea
          v-model="newDescription"
          rows="2"
          :placeholder="t('SALES_TASKS.DESCRIPTION_PLACEHOLDER')"
          class="!m-0 rounded-md border border-n-weak bg-n-solid-1 p-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
          data-test="new-task-description"
        />
      </div>

      <div class="flex items-center justify-end gap-1.5 pt-1">
        <Button
          type="button"
          size="xs"
          variant="faded"
          color="slate"
          :label="t('SALES_TASKS.ACTIONS.CANCEL')"
          @click="resetCreateForm"
        />
        <Button
          type="submit"
          size="xs"
          color="blue"
          :label="t('SALES_TASKS.ACTIONS.CREATE')"
          :disabled="isSubmitting || !newTitle.trim() || !newDueAt"
          data-test="submit-create-task"
        />
      </div>
    </form>

    <Banner v-if="actionError" color="ruby" role="alert">
      {{ actionError }}
    </Banner>

    <div
      v-if="isLoading && !tasks.length"
      role="status"
      class="flex items-center justify-center gap-2 py-4 text-xs text-n-slate-11"
    >
      <Spinner :size="18" />
    </div>

    <Banner
      v-else-if="loadError"
      color="ruby"
      role="alert"
      :action-label="t('SALES_TASKS.ACTIONS.REFRESH')"
      @action="fetchTasks"
    >
      {{ loadError }}
    </Banner>

    <div
      v-else-if="!tasks.length"
      class="rounded-lg bg-n-alpha-1 px-3 py-2.5 text-xs text-n-slate-11"
      data-test="sales-tasks-empty"
    >
      <p class="m-0">{{ t('SALES_TASKS.EMPTY_CONVERSATION') }}</p>
    </div>

    <div v-else class="flex flex-col gap-2" data-test="sales-tasks-list">
      <div
        v-for="task in tasks"
        :key="task.id"
        :data-test="`sales-task-item-${task.id}`"
        class="flex flex-col gap-2 rounded-lg border p-2.5"
        :class="
          isOverdue(task)
            ? 'border-n-ruby-6 bg-n-ruby-2/50'
            : 'border-n-weak bg-n-alpha-1'
        "
      >
        <form
          v-if="editingTaskId === task.id"
          class="flex flex-col gap-2"
          :data-test="`edit-task-form-${task.id}`"
          @submit.prevent="handleUpdate(task.id)"
        >
          <input
            v-model="editTitle"
            type="text"
            required
            maxlength="255"
            class="!m-0 h-8 rounded-md border border-n-weak bg-n-solid-1 px-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
            :data-test="`edit-task-title-${task.id}`"
          />
          <input
            v-model="editDueAt"
            type="datetime-local"
            required
            class="!m-0 h-8 rounded-md border border-n-weak bg-n-solid-1 px-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
            :data-test="`edit-task-due-at-${task.id}`"
          />
          <textarea
            v-model="editDescription"
            rows="2"
            :placeholder="t('SALES_TASKS.DESCRIPTION_PLACEHOLDER')"
            class="!m-0 rounded-md border border-n-weak bg-n-solid-1 p-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
            :data-test="`edit-task-description-${task.id}`"
          />
          <div class="flex items-center justify-end gap-1.5">
            <Button
              type="button"
              size="xs"
              variant="faded"
              color="slate"
              :label="t('SALES_TASKS.ACTIONS.CANCEL')"
              @click="cancelEdit"
            />
            <Button
              type="submit"
              size="xs"
              color="blue"
              :label="t('SALES_TASKS.ACTIONS.SAVE')"
              :disabled="isSubmitting || !editTitle.trim() || !editDueAt"
              :data-test="`save-edit-task-${task.id}`"
            />
          </div>
        </form>

        <template v-else>
          <div class="flex items-start justify-between gap-2">
            <div class="flex items-start gap-2 min-w-0">
              <button
                type="button"
                class="mt-0.5 flex size-4 shrink-0 items-center justify-center rounded border transition-colors"
                :class="
                  task.status === 'completed'
                    ? 'border-n-teal-9 bg-n-teal-9 text-white'
                    : 'border-n-strong bg-n-solid-1 hover:border-n-brand'
                "
                :title="
                  task.status === 'completed'
                    ? t('SALES_TASKS.ACTIONS.REOPEN')
                    : t('SALES_TASKS.ACTIONS.COMPLETE')
                "
                :data-test="`toggle-complete-task-${task.id}`"
                :disabled="isSubmitting"
                @click="toggleComplete(task)"
              >
                <Icon
                  v-if="task.status === 'completed'"
                  icon="i-lucide-check"
                  class="size-3"
                />
              </button>
              <div class="flex flex-col gap-0.5 min-w-0">
                <p
                  class="m-0 text-xs font-medium break-words"
                  :class="
                    task.status === 'completed'
                      ? 'line-through text-n-slate-10'
                      : 'text-n-slate-12'
                  "
                >
                  {{ task.title }}
                </p>
                <p
                  v-if="task.description"
                  class="m-0 text-[11px] text-n-slate-11 whitespace-pre-wrap break-words"
                >
                  {{ task.description }}
                </p>
              </div>
            </div>
            <NextLabel
              v-if="isOverdue(task)"
              compact
              color="ruby"
              :label="t('SALES_TASKS.BADGES.OVERDUE')"
              :data-test="`overdue-badge-${task.id}`"
            />
            <NextLabel
              v-else-if="task.status === 'completed'"
              compact
              color="teal"
              :label="t('SALES_TASKS.BADGES.COMPLETED')"
            />
          </div>

          <div
            class="flex flex-wrap items-center justify-between gap-2 text-[11px] text-n-slate-10"
          >
            <div class="flex items-center gap-2 min-w-0">
              <span class="inline-flex items-center gap-1">
                <Icon icon="i-lucide-clock" class="size-3 shrink-0" />
                <time>{{ formatDueAt(task.due_at) }}</time>
              </span>
              <span
                v-if="showAllScope && task.assignee?.name"
                class="inline-flex items-center gap-1 truncate rounded bg-n-alpha-2 px-1.5 py-0.5 text-[10px] text-n-slate-11"
                :data-test="`task-owner-${task.id}`"
              >
                <Icon icon="i-lucide-user" class="size-2.5 shrink-0" />
                <span class="truncate">{{ task.assignee.name }}</span>
              </span>
            </div>

            <div class="flex items-center gap-1">
              <Button
                type="button"
                size="xs"
                variant="ghost"
                color="slate"
                icon="i-lucide-pencil"
                :title="t('SALES_TASKS.ACTIONS.EDIT')"
                :disabled="isSubmitting"
                :data-test="`edit-task-${task.id}`"
                @click="startEdit(task)"
              />
              <Button
                type="button"
                size="xs"
                variant="ghost"
                color="ruby"
                icon="i-lucide-trash-2"
                :title="t('SALES_TASKS.ACTIONS.DELETE')"
                :disabled="isSubmitting"
                :data-test="`delete-task-${task.id}`"
                @click="handleDelete(task.id)"
              />
            </div>
          </div>
        </template>
      </div>
    </div>
  </div>
</template>
