<script setup>
import { computed, onMounted, onUnmounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMapGetter, useStore } from 'dashboard/composables/store';
import { dynamicTime, shortTimestamp } from 'shared/helpers/timeHelper';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import UnreadBadge from 'dashboard/components-next/Conversation/ConversationCard/UnreadBadge.vue';
import MessagePreview from './MessagePreview.vue';

const emit = defineEmits(['open']);

const REFRESH_INTERVAL_MS = 60000;

const { t } = useI18n();
const store = useStore();

const currentAccountId = useMapGetter('getCurrentAccountId');
const unreadGroupsCount = useMapGetter(
  'whatsappGroupsSummary/getUnreadGroupsCount'
);
const latestGroup = useMapGetter('whatsappGroupsSummary/getLatestGroup');

const nowTick = ref(0);
let refreshTimer = null;

const hasUnread = computed(() => unreadGroupsCount.value > 0);

const newCountLabel = computed(() =>
  t('CHAT_LIST.WHATSAPP_GROUPS_SHORTCUT.NEW_COUNT', {
    count: unreadGroupsCount.value,
  })
);

const formattedTime = computed(() => {
  const timestamp = latestGroup.value?.last_activity_at;
  if (!timestamp || nowTick.value < 0) return '';

  const short = shortTimestamp(dynamicTime(timestamp));
  if (short === 'now') {
    return t('CHAT_LIST.WHATSAPP_GROUPS_SHORTCUT.NOW');
  }
  return short;
});

const fetchSummary = () => {
  store.dispatch('whatsappGroupsSummary/get');
};

watch(currentAccountId, (nextAccountId, previousAccountId) => {
  if (nextAccountId && nextAccountId !== previousAccountId) {
    store.dispatch('whatsappGroupsSummary/clear');
    fetchSummary();
  }
});

onMounted(() => {
  fetchSummary();
  refreshTimer = setInterval(() => {
    nowTick.value += 1;
  }, REFRESH_INTERVAL_MS);
});

onUnmounted(() => {
  if (refreshTimer) {
    clearInterval(refreshTimer);
    refreshTimer = null;
  }
});
</script>

<template>
  <button
    type="button"
    data-testid="whatsapp-groups-shortcut"
    class="w-full text-left flex items-center gap-2.5 py-2.5 border-b cursor-pointer transition-colors group shrink-0"
    :class="
      hasUnread
        ? 'bg-n-teal-2 hover:bg-n-teal-3/70 border-b-n-teal-5 border-l-[3px] border-l-n-teal-9 ltr:pl-[9px] ltr:pr-3 rtl:pr-[9px] rtl:pl-3'
        : 'bg-n-surface-1 hover:bg-n-alpha-1 dark:hover:bg-n-alpha-3 border-b-n-slate-3 px-3'
    "
    @click="emit('open')"
  >
    <div
      class="size-8 rounded-full flex items-center justify-center shrink-0"
      :class="
        hasUnread
          ? 'bg-n-teal-3 text-n-teal-11'
          : 'bg-n-slate-3 text-n-slate-11'
      "
    >
      <Icon icon="i-lucide-users-round" class="size-4" />
    </div>

    <div class="flex-1 min-w-0">
      <div class="flex items-center justify-between gap-2">
        <div class="flex items-center gap-1.5 min-w-0">
          <span
            class="text-[13px] leading-5 truncate text-n-slate-12"
            :class="hasUnread ? 'font-semibold' : 'font-medium'"
          >
            {{ t('CHAT_LIST.WHATSAPP_GROUPS_SHORTCUT.TITLE') }}
          </span>
          <span
            v-if="hasUnread"
            data-testid="whatsapp-groups-shortcut-new-pill"
            class="text-[10px] font-semibold px-1.5 py-0.5 leading-none rounded bg-n-teal-3 text-n-teal-11 shrink-0"
          >
            {{ newCountLabel }}
          </span>
        </div>
        <span
          v-if="formattedTime"
          class="text-[11px] leading-4 shrink-0"
          :class="
            hasUnread
              ? 'text-n-teal-11 font-semibold'
              : 'text-n-slate-10 font-normal'
          "
        >
          {{ formattedTime }}
        </span>
      </div>

      <div class="flex items-center gap-1 min-w-0 mt-0.5 text-xs leading-4">
        <template v-if="latestGroup">
          <span
            class="shrink-0 max-w-[55%] truncate text-n-slate-12"
            :class="hasUnread ? 'font-semibold' : 'font-medium'"
          >
            {{ `${latestGroup.name}:` }}
          </span>
          <MessagePreview
            v-if="latestGroup.last_message"
            :message="latestGroup.last_message"
            :show-message-type="false"
            class="flex-1 min-w-0 text-xs leading-4 text-n-slate-11"
          />
          <span v-else class="flex-1 min-w-0 truncate text-n-slate-11">
            {{ t('CHAT_LIST.NO_MESSAGES') }}
          </span>
        </template>
        <span v-else class="truncate text-n-slate-11">
          {{ t('CHAT_LIST.WHATSAPP_GROUPS_SHORTCUT.EMPTY') }}
        </span>
      </div>
    </div>

    <div class="flex items-center gap-1.5 shrink-0">
      <UnreadBadge v-if="hasUnread" :count="unreadGroupsCount" />
      <Icon
        icon="i-lucide-chevron-right"
        class="size-4 text-n-slate-9 transition-transform group-hover:translate-x-0.5"
      />
    </div>
  </button>
</template>
