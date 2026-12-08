<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'dashboard/composables/store';
import {
  formatDateTimeInTimezone,
  resolveAccountTimezone,
} from 'dashboard/helper/scheduledMessages';

import Button from 'dashboard/components-next/button/Button.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import ScheduledMessageModal from './ScheduledMessageModal.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  inboxId: {
    type: Number,
    default: undefined,
  },
});

const { t, locale } = useI18n();
const store = useStore();

const loadError = ref(false);
const actionError = ref('');
const showModal = ref(false);
const editingScheduledMessage = ref(null);
const editingRecurringMessage = ref(null);

const STATUS_BADGE_COLORS = Object.freeze({
  draft: 'slate',
  pending: 'blue',
  processing: 'iris',
  sent: 'teal',
  failed: 'ruby',
  held: 'amber',
  cancelled: 'slate',
  active: 'teal',
  completed: 'slate',
});

const scheduledMessages = computed(
  () =>
    store?.getters?.['scheduledMessages/getScheduledMessages']?.(
      props.conversationId
    ) || []
);

const recurringMessages = computed(
  () =>
    store?.getters?.[
      'recurringScheduledMessages/getRecurringScheduledMessages'
    ]?.(props.conversationId) || []
);

const scheduledUIFlags = computed(
  () => store?.getters?.['scheduledMessages/getUIFlags'] || {}
);

const recurringUIFlags = computed(
  () => store?.getters?.['recurringScheduledMessages/getUIFlags'] || {}
);

const isLoading = computed(
  () =>
    Boolean(scheduledUIFlags.value.isFetching) ||
    Boolean(recurringUIFlags.value.isFetching)
);

const isMutating = computed(
  () =>
    Boolean(scheduledUIFlags.value.isUpdating) ||
    Boolean(scheduledUIFlags.value.isDeleting) ||
    Boolean(recurringUIFlags.value.isUpdating) ||
    Boolean(recurringUIFlags.value.isDeleting)
);

const conversationMeta = computed(
  () =>
    store?.getters?.['scheduledMessages/getMetaByConversation']?.(
      props.conversationId
    ) ||
    store?.getters?.['recurringScheduledMessages/getMetaByConversation']?.(
      props.conversationId
    ) ||
    {}
);

const currentAccount = computed(() => {
  const fromAuth = store?.getters?.getCurrentAccount;
  if (fromAuth && Object.keys(fromAuth).length) return fromAuth;
  const accountId = store?.getters?.getCurrentAccountId;
  return store?.getters?.['accounts/getAccount']?.(accountId) || {};
});

const accountTimezone = computed(() =>
  resolveAccountTimezone(
    conversationMeta.value?.timezone,
    currentAccount.value?.reporting_timezone
  )
);

const statusLabels = computed(() => ({
  draft: t('SCHEDULED_MESSAGES.STATUS.DRAFT'),
  pending: t('SCHEDULED_MESSAGES.STATUS.PENDING'),
  processing: t('SCHEDULED_MESSAGES.STATUS.PROCESSING'),
  sent: t('SCHEDULED_MESSAGES.STATUS.SENT'),
  failed: t('SCHEDULED_MESSAGES.STATUS.FAILED'),
  held: t('SCHEDULED_MESSAGES.STATUS.HELD'),
  cancelled: t('SCHEDULED_MESSAGES.STATUS.CANCELLED'),
  active: t('SCHEDULED_MESSAGES.STATUS.ACTIVE'),
  completed: t('SCHEDULED_MESSAGES.STATUS.COMPLETED'),
}));

const statusBadgeColor = status => STATUS_BADGE_COLORS[status] || 'slate';

const formatScheduledTime = (unixSeconds, itemTimezone) =>
  formatDateTimeInTimezone(
    unixSeconds,
    resolveAccountTimezone(itemTimezone, accountTimezone.value),
    locale.value
  );

const heldReasonText = item => {
  if (item.status_reason === 'customer_replied') {
    return t('SCHEDULED_MESSAGES.REASONS.CUSTOMER_REPLIED_HELD');
  }
  return (
    item.status_reason || t('SCHEDULED_MESSAGES.REASONS.CUSTOMER_REPLIED_HELD')
  );
};

const recurringCancellationText = item => {
  if (item.cancellation_reason === 'customer_replied') {
    return t('SCHEDULED_MESSAGES.REASONS.CUSTOMER_REPLIED_RECURRING');
  }
  return item.cancellation_reason;
};

const extractAttachmentName = attachment => {
  if (!attachment) return '';
  return (
    attachment.file_name ||
    attachment.filename ||
    attachment.name ||
    attachment.data_url?.split('/').pop() ||
    ''
  );
};

const extractAuthorName = record =>
  record?.author?.available_name || record?.author?.name || '';

const canEditSingle = item =>
  ['draft', 'pending', 'held'].includes(item.status);
const canCancelSingle = item => ['pending', 'held'].includes(item.status);
const canRetrySingle = item => item.status === 'failed';
const canDeleteSingle = item =>
  ['draft', 'pending', 'held', 'failed', 'cancelled'].includes(item.status);

const canEditRecurring = item => ['active', 'draft'].includes(item.status);
const canCancelRecurring = item => item.status === 'active';

const fetchAll = async () => {
  if (!props.conversationId || !store?.dispatch) return;
  loadError.value = false;
  actionError.value = '';
  try {
    await Promise.all([
      store.dispatch('scheduledMessages/get', props.conversationId),
      store.dispatch('recurringScheduledMessages/get', props.conversationId),
    ]);
  } catch {
    loadError.value = true;
  }
};

watch(
  () => props.conversationId,
  () => {
    fetchAll();
  },
  { immediate: true }
);

const openCreateModal = () => {
  editingScheduledMessage.value = null;
  editingRecurringMessage.value = null;
  showModal.value = true;
};

const openEditSingleModal = item => {
  editingRecurringMessage.value = null;
  editingScheduledMessage.value = item;
  showModal.value = true;
};

const openEditRecurringModal = item => {
  editingScheduledMessage.value = null;
  editingRecurringMessage.value = item;
  showModal.value = true;
};

const closeModal = () => {
  showModal.value = false;
  editingScheduledMessage.value = null;
  editingRecurringMessage.value = null;
};

const runAction = async (actionName, id) => {
  actionError.value = '';
  try {
    await store.dispatch(actionName, {
      conversationId: props.conversationId,
      id,
    });
  } catch (error) {
    actionError.value =
      error?.response?.data?.message ||
      error?.response?.data?.error ||
      error?.message ||
      t('SCHEDULED_MESSAGES.PANEL.ACTION_ERROR');
  }
};
</script>

<template>
  <div class="flex flex-col gap-3 p-3 text-sm text-n-slate-12">
    <div class="flex items-center justify-between gap-2">
      <div
        class="flex items-center gap-1.5 min-w-0 text-xs text-n-slate-11"
        data-test="panel-timezone"
      >
        <Icon icon="i-lucide-clock" class="size-3.5 shrink-0" />
        <span class="truncate">{{ accountTimezone }}</span>
      </div>
      <Button
        type="button"
        size="xs"
        variant="faded"
        color="blue"
        icon="i-lucide-plus"
        :label="t('SCHEDULED_MESSAGES.PANEL.SCHEDULE_BUTTON')"
        data-test="open-schedule-modal"
        @click="openCreateModal"
      />
    </div>

    <Banner v-if="actionError" color="ruby" role="alert">
      {{ actionError }}
    </Banner>

    <div
      v-if="isLoading && !scheduledMessages.length && !recurringMessages.length"
      role="status"
      class="flex items-center justify-center gap-2 py-4 text-xs text-n-slate-11"
    >
      <Spinner :size="18" />
      <span>{{ t('SCHEDULED_MESSAGES.PANEL.LOADING') }}</span>
    </div>

    <Banner
      v-else-if="loadError"
      color="ruby"
      role="alert"
      :action-label="t('SCHEDULED_MESSAGES.PANEL.RETRY_LOAD')"
      @action="fetchAll"
    >
      {{ t('SCHEDULED_MESSAGES.PANEL.LOAD_ERROR') }}
    </Banner>

    <div
      v-else-if="!scheduledMessages.length && !recurringMessages.length"
      class="rounded-lg bg-n-alpha-1 px-3 py-2.5 text-xs text-n-slate-11"
      data-test="scheduled-messages-empty"
    >
      <p class="m-0">{{ t('SCHEDULED_MESSAGES.PANEL.EMPTY') }}</p>
    </div>

    <template v-else>
      <section
        v-if="recurringMessages.length"
        class="flex flex-col gap-2"
        data-test="recurring-messages-section"
      >
        <h4 class="m-0 text-xs font-semibold text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.PANEL.RECURRENCES_TITLE') }}
        </h4>
        <div
          v-for="recurring in recurringMessages"
          :key="`recurring-${recurring.id}`"
          :data-test="`recurring-item-${recurring.id}`"
          class="flex flex-col gap-2 rounded-lg border border-n-weak bg-n-alpha-1 p-2.5"
        >
          <div class="flex items-center justify-between gap-2">
            <NextLabel
              compact
              :label="statusLabels[recurring.status] || recurring.status"
              :color="statusBadgeColor(recurring.status)"
            />
            <span class="text-[11px] text-n-slate-10">
              {{
                t('SCHEDULED_MESSAGES.PANEL.OCCURRENCES_SENT', {
                  count: recurring.occurrences_sent || 0,
                })
              }}
            </span>
          </div>

          <p
            v-if="recurring.recurrence_description"
            class="m-0 flex items-center gap-1.5 text-xs font-medium text-n-slate-12"
          >
            <Icon
              icon="i-lucide-repeat"
              class="size-3.5 shrink-0 text-n-blue-11"
            />
            <span>{{ recurring.recurrence_description }}</span>
          </p>

          <p
            v-if="recurring.content"
            class="m-0 text-xs text-n-slate-11 line-clamp-2 break-words"
          >
            {{ recurring.content }}
          </p>

          <p
            v-if="recurring.pending_scheduled_message?.scheduled_at"
            class="m-0 text-[11px] text-n-slate-10"
          >
            {{
              t('SCHEDULED_MESSAGES.PANEL.NEXT_TRIGGER', {
                date: formatScheduledTime(
                  recurring.pending_scheduled_message.scheduled_at,
                  recurring.timezone
                ),
              })
            }}
          </p>

          <p
            v-if="extractAuthorName(recurring)"
            class="m-0 flex items-center gap-1 text-[11px] text-n-slate-10"
            :data-test="`recurring-author-${recurring.id}`"
          >
            <Icon icon="i-lucide-user" class="size-3 shrink-0" />
            <span class="truncate">
              {{
                t('SCHEDULED_MESSAGES.PANEL.SCHEDULED_BY', {
                  name: extractAuthorName(recurring),
                })
              }}
            </span>
          </p>

          <div
            v-if="
              recurring.status === 'cancelled' && recurring.cancellation_reason
            "
            class="rounded-md bg-n-ruby-2 px-2 py-1.5 text-xs text-n-ruby-11"
            data-test="recurring-cancellation-reason"
          >
            {{ recurringCancellationText(recurring) }}
          </div>

          <div class="flex flex-wrap items-center gap-1.5">
            <Button
              v-if="canEditRecurring(recurring)"
              type="button"
              size="xs"
              variant="faded"
              color="slate"
              icon="i-lucide-pencil"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.EDIT')"
              :disabled="isMutating"
              :data-test="`edit-recurring-${recurring.id}`"
              @click="openEditRecurringModal(recurring)"
            />
            <Button
              v-if="canCancelRecurring(recurring)"
              type="button"
              size="xs"
              variant="faded"
              color="amber"
              icon="i-lucide-ban"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.CANCEL')"
              :disabled="isMutating"
              :data-test="`cancel-recurring-${recurring.id}`"
              @click="
                runAction('recurringScheduledMessages/cancel', recurring.id)
              "
            />
            <Button
              type="button"
              size="xs"
              variant="faded"
              color="ruby"
              icon="i-lucide-trash-2"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.DELETE')"
              :disabled="isMutating"
              :data-test="`delete-recurring-${recurring.id}`"
              @click="
                runAction('recurringScheduledMessages/delete', recurring.id)
              "
            />
          </div>
        </div>
      </section>

      <section
        v-if="scheduledMessages.length"
        class="flex flex-col gap-2"
        data-test="scheduled-messages-section"
      >
        <h4 class="m-0 text-xs font-semibold text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.PANEL.SCHEDULED_TITLE') }}
        </h4>
        <div
          v-for="item in scheduledMessages"
          :key="`scheduled-${item.id}`"
          :data-test="`scheduled-item-${item.id}`"
          class="flex flex-col gap-2 rounded-lg border border-n-weak bg-n-alpha-1 p-2.5"
        >
          <div class="flex items-center justify-between gap-2">
            <NextLabel
              compact
              :label="statusLabels[item.status] || item.status"
              :color="statusBadgeColor(item.status)"
              :data-test="`scheduled-status-${item.id}`"
            />
            <time class="text-[11px] font-medium text-n-slate-11">
              {{ formatScheduledTime(item.scheduled_at, item.timezone) }}
            </time>
          </div>

          <div class="flex flex-wrap items-center gap-1.5">
            <NextLabel
              v-if="item.recurring_scheduled_message_id"
              compact
              color="iris"
              :label="t('SCHEDULED_MESSAGES.PANEL.RECURRING_BADGE')"
            >
              <template #icon>
                <Icon icon="i-lucide-repeat" class="size-3" />
              </template>
            </NextLabel>
            <NextLabel
              v-if="item.template_params?.name"
              compact
              color="blue"
              :label="
                t('SCHEDULED_MESSAGES.PANEL.TEMPLATE_BADGE', {
                  name: item.template_params.name,
                })
              "
            />
            <span
              v-if="item.attachment"
              class="inline-flex items-center gap-1 rounded-md bg-n-alpha-2 px-1.5 py-0.5 text-[11px] text-n-slate-11"
            >
              <Icon icon="i-lucide-paperclip" class="size-3 shrink-0" />
              <span class="truncate max-w-[10rem]">
                {{ extractAttachmentName(item.attachment) }}
              </span>
            </span>
          </div>

          <p
            v-if="item.content"
            class="m-0 text-xs text-n-slate-12 whitespace-pre-wrap break-words"
          >
            {{ item.content }}
          </p>

          <p
            v-if="extractAuthorName(item)"
            class="m-0 flex items-center gap-1 text-[11px] text-n-slate-10"
            :data-test="`scheduled-author-${item.id}`"
          >
            <Icon icon="i-lucide-user" class="size-3 shrink-0" />
            <span class="truncate">
              {{
                t('SCHEDULED_MESSAGES.PANEL.SCHEDULED_BY', {
                  name: extractAuthorName(item),
                })
              }}
            </span>
          </p>

          <div
            v-if="item.status === 'failed'"
            class="rounded-md bg-n-ruby-2 px-2 py-1.5 text-xs text-n-ruby-11"
            role="alert"
            :data-test="`scheduled-failure-reason-${item.id}`"
          >
            {{
              item.failure_reason ||
              t('SCHEDULED_MESSAGES.PANEL.DEFAULT_FAILURE_REASON')
            }}
          </div>

          <div
            v-if="item.status === 'held'"
            class="rounded-md bg-n-amber-2 px-2 py-1.5 text-xs text-n-amber-11"
            :data-test="`scheduled-held-reason-${item.id}`"
          >
            {{ heldReasonText(item) }}
          </div>

          <div class="flex flex-wrap items-center gap-1.5">
            <Button
              v-if="canRetrySingle(item)"
              type="button"
              size="xs"
              variant="faded"
              color="blue"
              icon="i-lucide-refresh-cw"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.RETRY')"
              :disabled="isMutating"
              :data-test="`retry-scheduled-${item.id}`"
              @click="runAction('scheduledMessages/retry', item.id)"
            />
            <Button
              v-if="canEditSingle(item)"
              type="button"
              size="xs"
              variant="faded"
              color="slate"
              icon="i-lucide-pencil"
              :label="
                item.status === 'held'
                  ? t('SCHEDULED_MESSAGES.PANEL.ACTIONS.RESCHEDULE')
                  : t('SCHEDULED_MESSAGES.PANEL.ACTIONS.EDIT')
              "
              :disabled="isMutating"
              :data-test="`edit-scheduled-${item.id}`"
              @click="openEditSingleModal(item)"
            />
            <Button
              v-if="canCancelSingle(item)"
              type="button"
              size="xs"
              variant="faded"
              color="amber"
              icon="i-lucide-ban"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.CANCEL')"
              :disabled="isMutating"
              :data-test="`cancel-scheduled-${item.id}`"
              @click="runAction('scheduledMessages/cancel', item.id)"
            />
            <Button
              v-if="canDeleteSingle(item)"
              type="button"
              size="xs"
              variant="faded"
              color="ruby"
              icon="i-lucide-trash-2"
              :label="t('SCHEDULED_MESSAGES.PANEL.ACTIONS.DELETE')"
              :disabled="isMutating"
              :data-test="`delete-scheduled-${item.id}`"
              @click="runAction('scheduledMessages/delete', item.id)"
            />
          </div>
        </div>
      </section>
    </template>

    <ScheduledMessageModal
      v-if="showModal"
      :show="showModal"
      :conversation-id="conversationId"
      :inbox-id="inboxId"
      :scheduled-message="editingScheduledMessage"
      :recurring-scheduled-message="editingRecurringMessage"
      @close="closeModal"
    />
  </div>
</template>
