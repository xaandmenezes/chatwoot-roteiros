<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { format, isToday } from 'date-fns';
import { frontendURL } from 'dashboard/helper/URLHelper';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import LeadTemperatureBadge from 'dashboard/components-next/Conversation/LeadTemperatureBadge.vue';

const props = defineProps({
  conversation: {
    type: Object,
    required: true,
  },
  accountId: {
    type: [Number, String],
    required: true,
  },
  activeStages: {
    type: Array,
    default: () => [],
  },
  inactiveStage: {
    type: Object,
    default: null,
  },
  isMoving: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['moveStage', 'temperatureUpdated']);

const { t } = useI18n();

const contactName = computed(
  () =>
    props.conversation.contact?.name ||
    props.conversation.contact?.phone_number ||
    props.conversation.contact?.email ||
    `#${props.conversation.id}`
);

const contactIdentifier = computed(() => {
  const phone = props.conversation.contact?.phone_number;
  const email = props.conversation.contact?.email;
  if (phone && phone !== contactName.value) return phone;
  if (email && email !== contactName.value) return email;
  return '';
});

const conversationPath = computed(() =>
  frontendURL(
    `accounts/${props.accountId}/conversations/${props.conversation.id}`
  )
);

const conversationTemperature = computed(
  () =>
    props.conversation.custom_attributes?.temperatura_lead ||
    props.conversation.temperatura_lead ||
    ''
);

const assigneeName = computed(
  () =>
    props.conversation.assignee?.available_name ||
    props.conversation.assignee?.name ||
    ''
);

const lastMessage = computed(() => props.conversation.last_message || null);

const lastMessageDirection = computed(() => {
  if (!lastMessage.value) return null;
  if (lastMessage.value.private) return 'private';
  const msgType = lastMessage.value.message_type;
  if (msgType === 'incoming' || msgType === 0) return 'incoming';
  if (msgType === 'outgoing' || msgType === 1) return 'outgoing';
  return null;
});

const directionIcon = computed(() => {
  if (lastMessageDirection.value === 'private') return 'i-lucide-lock';
  if (lastMessageDirection.value === 'incoming') {
    return 'i-lucide-arrow-down-left';
  }
  if (lastMessageDirection.value === 'outgoing') {
    return 'i-lucide-arrow-up-right';
  }
  return 'i-lucide-message-square';
});

const directionIconClass = computed(() => {
  if (lastMessageDirection.value === 'private') return 'text-n-amber-10';
  if (lastMessageDirection.value === 'incoming') return 'text-n-blue-10';
  if (lastMessageDirection.value === 'outgoing') return 'text-n-teal-10';
  return 'text-n-slate-9';
});

const formattedTimestamp = computed(() => {
  const raw =
    lastMessage.value?.created_at || props.conversation.last_activity_at;
  if (!raw) return '';
  const date = typeof raw === 'number' ? new Date(raw * 1000) : new Date(raw);
  if (Number.isNaN(date.getTime())) return '';
  return isToday(date) ? format(date, 'HH:mm') : format(date, 'dd/MM HH:mm');
});

const selectedStageValue = computed(() => {
  if (props.inactiveStage) return '__inactive__';
  if (
    props.conversation.psr_funnel_stage_id === null ||
    props.conversation.psr_funnel_stage_id === undefined
  ) {
    return '';
  }
  return String(props.conversation.psr_funnel_stage_id);
});

const onStageSelectChange = event => {
  const rawValue = event.target.value;
  if (rawValue === '__inactive__') return;
  const stageId = rawValue === '' ? null : Number(rawValue);
  emit('moveStage', {
    conversationId: props.conversation.id,
    stageId,
  });
};

const onTemperatureUpdated = nextValue => {
  emit('temperatureUpdated', {
    conversationId: props.conversation.id,
    temperature: nextValue,
  });
};
</script>

<template>
  <article
    :data-testid="`kanban-card-${conversation.id}`"
    :data-conversation-id="conversation.id"
    class="group flex flex-col gap-2.5 p-3 rounded-xl border border-n-weak bg-n-solid-1 hover:border-n-strong shadow-xs transition-colors cursor-grab active:cursor-grabbing"
  >
    <!-- Header: Contact + Conversation link -->
    <div class="flex items-start justify-between gap-2">
      <div class="min-w-0 flex-1">
        <router-link
          :to="conversationPath"
          data-testid="open-conversation-link"
          :title="t('COMMERCIAL_KANBAN.CARD.OPEN_CONVERSATION')"
          class="inline-flex items-center gap-1 max-w-full text-sm font-semibold text-n-slate-12 hover:text-n-brand transition-colors"
        >
          <span class="truncate">{{ contactName }}</span>
          <Icon
            icon="i-lucide-arrow-up-right"
            class="size-3.5 shrink-0 opacity-60 group-hover:opacity-100"
          />
        </router-link>
        <p
          v-if="contactIdentifier"
          class="m-0 text-[11px] text-n-slate-10 truncate"
        >
          {{ contactIdentifier }}
        </p>
      </div>

      <div class="flex items-center gap-1.5 shrink-0">
        <span
          v-if="conversation.unread_count > 0"
          data-testid="card-unread-count"
          class="inline-flex items-center justify-center min-w-[18px] h-[18px] px-1 rounded-full bg-n-teal-9 text-white text-[10px] font-semibold"
        >
          {{ conversation.unread_count }}
        </span>
        <span class="text-[11px] font-mono text-n-slate-10">
          {{ `#${conversation.id}` }}
        </span>
      </div>
    </div>

    <!-- Badges row: Temperature + Inactive stage indicator -->
    <div class="flex flex-wrap items-center gap-1.5">
      <LeadTemperatureBadge
        :value="conversationTemperature"
        :conversation-id="conversation.id"
        editable
        compact
        @updated="onTemperatureUpdated"
      />
      <span
        v-if="inactiveStage"
        data-testid="inactive-stage-badge"
        class="inline-flex items-center gap-1 h-5 px-1.5 rounded-md border border-n-weak bg-n-alpha-2 text-[11px] text-n-slate-10"
      >
        <Icon icon="i-lucide-archive" class="size-3 shrink-0" />
        <span class="truncate max-w-[140px]">
          {{
            t('COMMERCIAL_KANBAN.INACTIVE_STAGE_BADGE', {
              name: inactiveStage.name,
            })
          }}
        </span>
      </span>
    </div>

    <!-- Message preview -->
    <div
      data-testid="card-message-preview"
      class="flex flex-col gap-1 rounded-lg bg-n-alpha-1 px-2.5 py-2"
    >
      <div class="flex items-start gap-1.5 min-w-0">
        <Icon
          :icon="directionIcon"
          class="size-3.5 mt-0.5 shrink-0"
          :class="directionIconClass"
        />
        <p
          class="m-0 text-xs text-n-slate-11 line-clamp-2 break-words flex-1 min-w-0"
        >
          {{ lastMessage?.content || t('COMMERCIAL_KANBAN.CARD.NO_MESSAGES') }}
        </p>
      </div>
      <div
        v-if="formattedTimestamp || conversation.inbox?.name"
        class="flex items-center justify-between gap-2 text-[10px] text-n-slate-10"
      >
        <span class="truncate">{{ conversation.inbox?.name || '' }}</span>
        <span v-if="formattedTimestamp" class="shrink-0 tabular-nums">
          {{ formattedTimestamp }}
        </span>
      </div>
    </div>

    <!-- Footer: Assignee Avatar + Accessible stage dropdown -->
    <div
      class="flex items-center justify-between gap-2 pt-1 border-t border-n-weak/70"
    >
      <div
        data-testid="card-assignee"
        class="flex items-center gap-1.5 min-w-0 flex-1"
      >
        <Avatar
          v-if="conversation.assignee"
          :src="conversation.assignee.thumbnail || ''"
          :name="assigneeName"
          :size="20"
          rounded-full
        />
        <span
          v-else
          class="size-5 rounded-full bg-n-alpha-2 flex items-center justify-center shrink-0"
        >
          <Icon icon="i-lucide-user-x" class="size-3 text-n-slate-10" />
        </span>
        <span class="text-xs text-n-slate-11 truncate">
          {{ assigneeName || t('COMMERCIAL_KANBAN.CARD.UNASSIGNED') }}
        </span>
      </div>

      <select
        :value="selectedStageValue"
        :disabled="isMoving"
        :aria-label="t('COMMERCIAL_KANBAN.CARD.MOVE_TO_STAGE')"
        data-testid="card-stage-select"
        class="!m-0 !h-7 !w-auto !py-0 !pl-2 !pr-6 max-w-[140px] rounded-md border border-n-weak bg-n-solid-2 text-[11px] font-medium text-n-slate-12 focus:outline-none focus:border-n-brand disabled:opacity-50"
        @change="onStageSelectChange"
        @click.stop
      >
        <option v-if="inactiveStage" value="__inactive__" disabled>
          {{ inactiveStage.name }}
        </option>
        <option value="">
          {{ t('COMMERCIAL_KANBAN.NO_STAGE') }}
        </option>
        <option
          v-for="stage in activeStages"
          :key="stage.id"
          :value="String(stage.id)"
        >
          {{ stage.name }}
        </option>
      </select>
    </div>
  </article>
</template>
