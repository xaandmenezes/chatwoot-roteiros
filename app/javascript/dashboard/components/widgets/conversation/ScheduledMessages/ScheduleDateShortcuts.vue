<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Button from 'dashboard/components-next/button/Button.vue';
import {
  SCHEDULE_SHORTCUT_PRESETS,
  buildShortcutDatetime,
} from 'dashboard/helper/scheduledMessages';

const props = defineProps({
  timezone: {
    type: String,
    default: 'UTC',
  },
  activePreset: {
    type: String,
    default: '',
  },
  disabled: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['select']);

const { t } = useI18n();

const presetLabels = computed(() => ({
  in_1_hour: t('SCHEDULED_MESSAGES.SHORTCUTS.IN_1_HOUR'),
  tomorrow_morning: t('SCHEDULED_MESSAGES.SHORTCUTS.TOMORROW_MORNING'),
  next_monday: t('SCHEDULED_MESSAGES.SHORTCUTS.NEXT_MONDAY'),
}));

const selectPreset = preset => {
  const value = buildShortcutDatetime(preset, props.timezone);
  if (!value) return;
  emit('select', { preset, value });
};
</script>

<template>
  <div class="flex flex-col gap-1.5">
    <span class="text-xs font-medium text-n-slate-11">
      {{ t('SCHEDULED_MESSAGES.SHORTCUTS.LABEL') }}
    </span>
    <div class="flex flex-wrap gap-2">
      <Button
        v-for="preset in SCHEDULE_SHORTCUT_PRESETS"
        :key="preset"
        type="button"
        size="xs"
        :variant="activePreset === preset ? 'solid' : 'faded'"
        :color="activePreset === preset ? 'blue' : 'slate'"
        :label="presetLabels[preset]"
        :disabled="disabled"
        :data-test="`shortcut-${preset}`"
        @click="selectPreset(preset)"
      />
    </div>
  </div>
</template>
