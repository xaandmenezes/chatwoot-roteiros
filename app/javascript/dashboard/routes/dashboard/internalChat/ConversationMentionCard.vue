<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  mention: {
    type: Object,
    required: true,
  },
  accountId: {
    type: [Number, String],
    default: '',
  },
});

const { t } = useI18n();

const displayId = computed(
  () => props.mention.display_id || props.mention.conversation_id
);

const isAuthorized = computed(() => Boolean(props.mention.authorized));

const conversationRoute = computed(() => ({
  name: 'inbox_conversation',
  params: {
    accountId: props.accountId,
    conversation_id: displayId.value,
  },
}));
</script>

<template>
  <RouterLink
    v-if="isAuthorized"
    :to="conversationRoute"
    class="mt-1.5 flex items-center justify-between gap-3 rounded-lg border border-n-weak bg-n-solid-2 px-3 py-2 hover:bg-n-alpha-1 transition-colors max-w-md"
    data-testid="conversation-mention-authorized"
  >
    <div class="flex items-center gap-2.5 min-w-0">
      <div
        class="flex items-center justify-center size-7 rounded-lg bg-n-brand/10 text-n-brand shrink-0"
      >
        <Icon icon="i-lucide-message-square" class="size-4" />
      </div>
      <div class="min-w-0 flex flex-col">
        <div class="flex items-center gap-1.5">
          <span class="text-xs font-semibold text-n-brand">
            #{{ displayId }}
          </span>
          <span
            v-if="mention.contact_name"
            class="text-xs font-medium text-n-slate-12 truncate"
          >
            {{ mention.contact_name }}
          </span>
        </div>
        <span
          v-if="mention.inbox_name || mention.status"
          class="text-xs text-n-slate-10 truncate"
        >
          {{ [mention.inbox_name, mention.status].filter(Boolean).join(' · ') }}
        </span>
      </div>
    </div>
    <Icon
      icon="i-lucide-arrow-up-right"
      class="size-4 text-n-slate-10 shrink-0"
    />
  </RouterLink>

  <div
    v-else
    class="mt-1.5 inline-flex items-center gap-1.5 rounded-lg border border-n-weak bg-n-alpha-1 px-2.5 py-1 text-xs text-n-slate-10"
    data-testid="conversation-mention-restricted"
  >
    <Icon icon="i-lucide-lock" class="size-3.5 shrink-0" />
    <span class="font-medium">#{{ displayId }}</span>
    <span>{{ t('INTERNAL_CHAT.MENTIONS.RESTRICTED') }}</span>
  </div>
</template>
