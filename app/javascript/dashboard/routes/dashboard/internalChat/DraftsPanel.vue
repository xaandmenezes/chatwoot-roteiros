<script setup>
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';

defineProps({
  drafts: {
    type: Array,
    default: () => [],
  },
  channels: {
    type: Array,
    default: () => [],
  },
});

const emit = defineEmits(['openChannel', 'discardDraft', 'close']);

const { t } = useI18n();

const getChannelName = (channels, channelId) => {
  const channel = channels.find(item => Number(item.id) === Number(channelId));
  return channel?.name || `#${channelId}`;
};
</script>

<template>
  <section class="flex flex-col flex-1 h-full min-w-0 bg-n-surface-1">
    <header
      class="flex items-center justify-between px-4 h-14 border-b border-n-weak shrink-0"
    >
      <div class="flex items-center gap-2">
        <Icon icon="i-lucide-file-edit" class="size-4 text-n-slate-11" />
        <h2 class="text-sm font-semibold text-n-slate-12">
          {{ t('INTERNAL_CHAT.DRAFTS.TITLE') }}
        </h2>
      </div>
      <Button
        size="xs"
        variant="ghost"
        color="slate"
        icon="i-lucide-x"
        @click="emit('close')"
      />
    </header>

    <div class="flex-1 overflow-y-auto p-4 flex flex-col gap-2">
      <div
        v-if="!drafts.length"
        class="flex flex-col items-center justify-center flex-1 text-center gap-2 text-n-slate-10"
      >
        <Icon icon="i-lucide-file-text" class="size-8" />
        <p class="text-sm">{{ t('INTERNAL_CHAT.DRAFTS.EMPTY') }}</p>
      </div>

      <div
        v-for="draft in drafts"
        :key="`${draft.channel_id}-${draft.parent_id || 'root'}`"
        class="rounded-xl border border-n-weak bg-n-solid-2 p-3 flex items-start justify-between gap-3"
      >
        <button
          type="button"
          class="flex-1 text-start min-w-0 flex flex-col gap-1"
          @click="emit('openChannel', draft.channel_id)"
        >
          <span class="text-xs font-semibold text-n-brand">
            {{ getChannelName(channels, draft.channel_id) }}
          </span>
          <p class="text-sm text-n-slate-12 line-clamp-2 break-words">
            {{ draft.content }}
          </p>
        </button>
        <div class="flex items-center gap-1 shrink-0">
          <Button
            size="xs"
            variant="ghost"
            color="slate"
            icon="i-lucide-arrow-right"
            @click="emit('openChannel', draft.channel_id)"
          />
          <Button
            size="xs"
            variant="ghost"
            color="ruby"
            icon="i-lucide-trash-2"
            @click="
              emit('discardDraft', {
                channelId: draft.channel_id,
                parentId: draft.parent_id || null,
              })
            "
          />
        </div>
      </div>
    </div>
  </section>
</template>
