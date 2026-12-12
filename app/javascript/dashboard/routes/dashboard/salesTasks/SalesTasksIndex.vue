<script setup>
import { computed, onMounted, onUnmounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'dashboard/composables/store';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';

import Button from 'dashboard/components-next/button/Button.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';

const { t, locale } = useI18n();
const store = useStore();

const activeTab = ref('active');
const searchQuery = ref('');
const loadError = ref('');
const actionError = ref('');

const editingTaskId = ref(null);
const editTitle = ref('');
const editDescription = ref('');
const editDueAt = ref('');

const accountId = computed(() => store?.getters?.getCurrentAccountId);
const allTasks = computed(() => store?.getters?.['salesTasks/getTasks'] || []);
const counts = computed(
  () =>
    store?.getters?.['salesTasks/getCounts'] || {
      overdue: 0,
      today: 0,
      upcoming: 0,
      completed: 0,
    }
);
const uiFlags = computed(() => store?.getters?.['salesTasks/getUIFlags'] || {});

const isLoading = computed(() => Boolean(uiFlags.value.isFetching));
const isMutating = computed(
  () => Boolean(uiFlags.value.isUpdating) || Boolean(uiFlags.value.isDeleting)
);

const pendingTotal = computed(
  () =>
    (counts.value.overdue || 0) +
    (counts.value.today || 0) +
    (counts.value.upcoming || 0)
);

const filteredTasks = computed(() => {
  const q = searchQuery.value.trim().toLowerCase();
  if (!q) return allTasks.value;
  return allTasks.value.filter(task => {
    const haystack = [
      task.title,
      task.description,
      task.contact?.name,
      task.contact?.phone_number,
    ]
      .filter(Boolean)
      .join(' ')
      .toLowerCase();
    return haystack.includes(q);
  });
});

const tasksByBucket = computed(() => {
  const grouped = {
    overdue: [],
    today: [],
    upcoming: [],
    completed: [],
  };
  filteredTasks.value.forEach(task => {
    const bucket = task.bucket;
    if (bucket && Object.hasOwn(grouped, bucket)) {
      grouped[bucket].push(task);
    }
  });
  return grouped;
});

const activeBucketSections = computed(() => [
  {
    key: 'overdue',
    title: t('SALES_TASKS.BUCKETS.OVERDUE'),
    tasks: tasksByBucket.value.overdue,
    isOverdue: true,
  },
  {
    key: 'today',
    title: t('SALES_TASKS.BUCKETS.TODAY'),
    tasks: tasksByBucket.value.today,
    isOverdue: false,
  },
  {
    key: 'upcoming',
    title: t('SALES_TASKS.BUCKETS.UPCOMING'),
    tasks: tasksByBucket.value.upcoming,
    isOverdue: false,
  },
]);

const toDateTimeLocalValue = dateInput => {
  const date = dateInput instanceof Date ? dateInput : new Date(dateInput);
  if (Number.isNaN(date.getTime())) return '';
  const pad = n => String(n).padStart(2, '0');
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(
    date.getDate()
  )}T${pad(date.getHours())}:${pad(date.getMinutes())}`;
};

const formatDueAt = iso => {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return '';
  const resolvedLocale = locale.value === 'pt_BR' ? 'pt-BR' : locale.value;
  return new Intl.DateTimeFormat(resolvedLocale || 'pt-BR', {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    hour: '2-digit',
    minute: '2-digit',
  }).format(date);
};

const conversationRoute = displayId =>
  `/app/accounts/${accountId.value}/conversations/${displayId}`;

const fetchTasks = async () => {
  if (!store?.dispatch) return;
  loadError.value = '';
  try {
    await store.dispatch('salesTasks/fetchTasks');
  } catch {
    loadError.value = t('SALES_TASKS.ERRORS.LOAD');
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
    await store.dispatch('salesTasks/updateTask', {
      id: taskId,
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
      ? 'salesTasks/reopenTask'
      : 'salesTasks/completeTask';
  try {
    await store.dispatch(action, task.id);
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.UPDATE');
  }
};

const handleDelete = async taskId => {
  actionError.value = '';
  try {
    await store.dispatch('salesTasks/deleteTask', taskId);
    if (editingTaskId.value === taskId) {
      cancelEdit();
    }
  } catch {
    actionError.value = t('SALES_TASKS.ERRORS.DELETE');
  }
};

const onSalesTaskDueNotification = () => {
  fetchTasks();
};

onMounted(() => {
  fetchTasks();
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
  <div
    class="flex flex-col w-full h-full overflow-hidden bg-n-surface-1 px-6 py-5 gap-4"
  >
    <header class="flex flex-wrap items-center justify-between gap-3 shrink-0">
      <div class="flex flex-col gap-0.5 min-w-0">
        <div class="flex items-center gap-2.5">
          <h1 class="m-0 text-xl font-semibold text-n-slate-12">
            {{ t('SALES_TASKS.TITLE') }}
          </h1>
          <NextLabel
            v-if="counts.overdue > 0"
            compact
            color="ruby"
            :label="`${counts.overdue} ${t('SALES_TASKS.BUCKETS.OVERDUE')}`"
            data-test="header-overdue-badge"
          />
        </div>
        <p class="m-0 text-xs text-n-slate-10">
          {{ t('SALES_TASKS.SUBTITLE') }}
        </p>
      </div>

      <div class="flex flex-wrap items-center gap-2">
        <input
          v-model="searchQuery"
          type="search"
          :placeholder="t('SALES_TASKS.TITLE_PLACEHOLDER')"
          class="!m-0 !h-8 !w-56 !px-3 rounded-lg border border-n-weak bg-n-solid-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
          data-test="tasks-search-input"
        />
        <Button
          type="button"
          size="sm"
          variant="faded"
          color="slate"
          icon="i-lucide-refresh-cw"
          :label="t('SALES_TASKS.ACTIONS.REFRESH')"
          :disabled="isLoading"
          data-test="refresh-tasks"
          @click="fetchTasks"
        />
      </div>
    </header>

    <div class="flex items-center gap-2 border-b border-n-weak pb-2 shrink-0">
      <button
        type="button"
        class="inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-medium transition-colors"
        :class="
          activeTab === 'active'
            ? 'bg-n-brand text-white'
            : 'bg-n-solid-2 text-n-slate-11 hover:bg-n-alpha-2'
        "
        data-test="tab-active"
        @click="activeTab = 'active'"
      >
        <span>{{ t('SALES_TASKS.TABS.ACTIVE') }}</span>
        <span
          class="rounded-full px-1.5 py-0.2 text-[11px] font-semibold"
          :class="
            activeTab === 'active'
              ? 'bg-white/20 text-white'
              : 'bg-n-alpha-2 text-n-slate-12'
          "
        >
          {{ pendingTotal }}
        </span>
      </button>

      <button
        type="button"
        class="inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 text-xs font-medium transition-colors"
        :class="
          activeTab === 'completed'
            ? 'bg-n-brand text-white'
            : 'bg-n-solid-2 text-n-slate-11 hover:bg-n-alpha-2'
        "
        data-test="tab-completed"
        @click="activeTab = 'completed'"
      >
        <span>{{ t('SALES_TASKS.TABS.COMPLETED') }}</span>
        <span
          class="rounded-full px-1.5 py-0.2 text-[11px] font-semibold"
          :class="
            activeTab === 'completed'
              ? 'bg-white/20 text-white'
              : 'bg-n-alpha-2 text-n-slate-12'
          "
        >
          {{ counts.completed || 0 }}
        </span>
      </button>
    </div>

    <Banner v-if="actionError" color="ruby" role="alert">
      {{ actionError }}
    </Banner>

    <div
      v-if="isLoading && !allTasks.length"
      role="status"
      class="flex flex-1 items-center justify-center gap-2 text-sm text-n-slate-11"
    >
      <Spinner :size="24" />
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
      v-else
      class="flex-1 overflow-y-auto flex flex-col gap-5 pr-1"
      data-test="sales-tasks-content"
    >
      <template v-if="activeTab === 'active'">
        <section
          v-for="section in activeBucketSections"
          :key="section.key"
          :data-test="`bucket-section-${section.key}`"
          class="flex flex-col gap-2.5 rounded-xl border p-4"
          :class="
            section.isOverdue && section.tasks.length
              ? 'border-n-ruby-6 bg-n-ruby-2/50'
              : 'border-n-weak bg-n-solid-2'
          "
        >
          <div class="flex items-center justify-between gap-2">
            <div class="flex items-center gap-2">
              <Icon
                :icon="
                  section.isOverdue
                    ? 'i-lucide-alert-circle'
                    : section.key === 'today'
                      ? 'i-lucide-calendar-clock'
                      : 'i-lucide-calendar-days'
                "
                class="size-4"
                :class="
                  section.isOverdue ? 'text-n-ruby-11' : 'text-n-slate-11'
                "
              />
              <h2
                class="m-0 text-sm font-semibold"
                :class="
                  section.isOverdue ? 'text-n-ruby-11' : 'text-n-slate-12'
                "
              >
                {{ section.title }}
              </h2>
              <span
                class="rounded-full px-2 py-0.5 text-xs font-semibold"
                :class="
                  section.isOverdue && section.tasks.length
                    ? 'bg-n-ruby-3 text-n-ruby-11'
                    : 'bg-n-alpha-2 text-n-slate-11'
                "
              >
                {{ section.tasks.length }}
              </span>
            </div>
          </div>

          <p
            v-if="!section.tasks.length"
            class="m-0 text-xs text-n-slate-10"
            :data-test="`bucket-empty-${section.key}`"
          >
            {{ t('SALES_TASKS.EMPTY_BUCKET') }}
          </p>

          <div v-else class="flex flex-col gap-2">
            <div
              v-for="task in section.tasks"
              :key="task.id"
              :data-test="`task-card-${task.id}`"
              class="flex flex-col gap-2 rounded-lg border p-3 transition-colors"
              :class="
                section.isOverdue || task.is_overdue
                  ? 'border-n-ruby-6 bg-n-ruby-2/50'
                  : 'border-n-weak bg-n-solid-1'
              "
            >
              <form
                v-if="editingTaskId === task.id"
                class="flex flex-col gap-2"
                :data-test="`edit-task-form-${task.id}`"
                @submit.prevent="handleUpdate(task.id)"
              >
                <div class="grid grid-cols-1 gap-2 sm:grid-cols-2">
                  <input
                    v-model="editTitle"
                    type="text"
                    required
                    maxlength="255"
                    class="!m-0 !h-8 !px-2.5 rounded-md border border-n-weak bg-n-solid-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
                    :data-test="`edit-task-title-${task.id}`"
                  />
                  <input
                    v-model="editDueAt"
                    type="datetime-local"
                    required
                    class="!m-0 !h-8 !px-2.5 rounded-md border border-n-weak bg-n-solid-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
                    :data-test="`edit-task-due-at-${task.id}`"
                  />
                </div>
                <textarea
                  v-model="editDescription"
                  rows="2"
                  :placeholder="t('SALES_TASKS.DESCRIPTION_PLACEHOLDER')"
                  class="!m-0 rounded-md border border-n-weak bg-n-solid-2 p-2 text-xs text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
                <div class="flex items-center justify-end gap-2">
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
                    :disabled="isMutating || !editTitle.trim() || !editDueAt"
                    :data-test="`save-edit-task-${task.id}`"
                  />
                </div>
              </form>

              <template v-else>
                <div class="flex flex-wrap items-start justify-between gap-2">
                  <div class="flex items-start gap-2.5 min-w-0 flex-1">
                    <button
                      type="button"
                      class="mt-0.5 flex size-4 shrink-0 items-center justify-center rounded border border-n-strong bg-n-solid-2 hover:border-n-brand"
                      :title="t('SALES_TASKS.ACTIONS.COMPLETE')"
                      :disabled="isMutating"
                      :data-test="`complete-task-${task.id}`"
                      @click="toggleComplete(task)"
                    />
                    <div class="flex flex-col gap-1 min-w-0">
                      <div class="flex flex-wrap items-center gap-2">
                        <span class="text-sm font-medium text-n-slate-12">
                          {{ task.title }}
                        </span>
                        <NextLabel
                          v-if="section.isOverdue || task.is_overdue"
                          compact
                          color="ruby"
                          :label="t('SALES_TASKS.BADGES.OVERDUE')"
                          :data-test="`task-overdue-badge-${task.id}`"
                        />
                      </div>
                      <p
                        v-if="task.description"
                        class="m-0 text-xs text-n-slate-11 whitespace-pre-wrap break-words"
                      >
                        {{ task.description }}
                      </p>
                    </div>
                  </div>

                  <div class="flex items-center gap-1.5 shrink-0">
                    <router-link
                      v-if="task.conversation_display_id"
                      :to="conversationRoute(task.conversation_display_id)"
                      class="inline-flex items-center gap-1 rounded-md border border-n-weak bg-n-solid-2 px-2 py-1 text-xs font-medium text-n-blue-11 hover:bg-n-alpha-2"
                      :data-test="`open-conversation-${task.id}`"
                    >
                      <Icon icon="i-lucide-message-square" class="size-3.5" />
                      <span>
                        {{ t('SALES_TASKS.ACTIONS.OPEN_CONVERSATION') }}
                      </span>
                    </router-link>
                    <Button
                      type="button"
                      size="xs"
                      variant="faded"
                      color="slate"
                      icon="i-lucide-pencil"
                      :label="t('SALES_TASKS.ACTIONS.EDIT')"
                      :disabled="isMutating"
                      :data-test="`edit-task-${task.id}`"
                      @click="startEdit(task)"
                    />
                    <Button
                      type="button"
                      size="xs"
                      variant="faded"
                      color="ruby"
                      icon="i-lucide-trash-2"
                      :label="t('SALES_TASKS.ACTIONS.DELETE')"
                      :disabled="isMutating"
                      :data-test="`delete-task-${task.id}`"
                      @click="handleDelete(task.id)"
                    />
                  </div>
                </div>

                <div
                  class="flex flex-wrap items-center gap-3 text-xs text-n-slate-10 pl-6"
                >
                  <span
                    v-if="task.contact?.name"
                    class="inline-flex items-center gap-1 text-n-slate-11"
                    :data-test="`task-contact-${task.id}`"
                  >
                    <Icon icon="i-lucide-user" class="size-3.5 shrink-0" />
                    <span>{{ task.contact.name }}</span>
                    <span
                      v-if="task.contact.phone_number"
                      class="text-n-slate-10"
                    >
                      {{ `· ${task.contact.phone_number}` }}
                    </span>
                  </span>
                  <span class="inline-flex items-center gap-1">
                    <Icon icon="i-lucide-clock" class="size-3.5 shrink-0" />
                    <time>{{ formatDueAt(task.due_at) }}</time>
                  </span>
                </div>
              </template>
            </div>
          </div>
        </section>
      </template>

      <template v-else>
        <section
          data-test="bucket-section-completed"
          class="flex flex-col gap-2.5 rounded-xl border border-n-weak bg-n-solid-2 p-4"
        >
          <div class="flex items-center gap-2">
            <Icon
              icon="i-lucide-check-circle-2"
              class="size-4 text-n-teal-11"
            />
            <h2 class="m-0 text-sm font-semibold text-n-slate-12">
              {{ t('SALES_TASKS.BUCKETS.COMPLETED') }}
            </h2>
            <span
              class="rounded-full bg-n-alpha-2 px-2 py-0.5 text-xs font-semibold text-n-slate-11"
            >
              {{ tasksByBucket.completed.length }}
            </span>
          </div>

          <p
            v-if="!tasksByBucket.completed.length"
            class="m-0 text-xs text-n-slate-10"
            data-test="completed-empty"
          >
            {{ t('SALES_TASKS.EMPTY_COMPLETED') }}
          </p>

          <div v-else class="flex flex-col gap-2">
            <div
              v-for="task in tasksByBucket.completed"
              :key="task.id"
              :data-test="`task-card-${task.id}`"
              class="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-n-weak bg-n-solid-1 p-3"
            >
              <div class="flex flex-col gap-1 min-w-0">
                <div class="flex items-center gap-2">
                  <span
                    class="text-sm font-medium line-through text-n-slate-10"
                  >
                    {{ task.title }}
                  </span>
                  <NextLabel
                    compact
                    color="teal"
                    :label="t('SALES_TASKS.BADGES.COMPLETED')"
                  />
                </div>
                <div
                  class="flex flex-wrap items-center gap-3 text-xs text-n-slate-10"
                >
                  <span v-if="task.contact?.name">
                    {{ task.contact.name }}
                  </span>
                  <time>{{ formatDueAt(task.due_at) }}</time>
                </div>
              </div>

              <div class="flex items-center gap-1.5">
                <router-link
                  v-if="task.conversation_display_id"
                  :to="conversationRoute(task.conversation_display_id)"
                  class="inline-flex items-center gap-1 rounded-md border border-n-weak bg-n-solid-2 px-2 py-1 text-xs font-medium text-n-blue-11 hover:bg-n-alpha-2"
                >
                  <Icon icon="i-lucide-message-square" class="size-3.5" />
                  <span>{{ t('SALES_TASKS.ACTIONS.OPEN_CONVERSATION') }}</span>
                </router-link>
                <Button
                  type="button"
                  size="xs"
                  variant="faded"
                  color="slate"
                  icon="i-lucide-rotate-ccw"
                  :label="t('SALES_TASKS.ACTIONS.REOPEN')"
                  :disabled="isMutating"
                  :data-test="`reopen-task-${task.id}`"
                  @click="toggleComplete(task)"
                />
                <Button
                  type="button"
                  size="xs"
                  variant="faded"
                  color="ruby"
                  icon="i-lucide-trash-2"
                  :label="t('SALES_TASKS.ACTIONS.DELETE')"
                  :disabled="isMutating"
                  :data-test="`delete-task-${task.id}`"
                  @click="handleDelete(task.id)"
                />
              </div>
            </div>
          </div>
        </section>
      </template>
    </div>
  </div>
</template>
