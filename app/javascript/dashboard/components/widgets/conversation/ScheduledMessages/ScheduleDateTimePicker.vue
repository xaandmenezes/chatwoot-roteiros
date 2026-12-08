<script setup>
import { computed, nextTick, ref, watch } from 'vue';
import { onClickOutside } from '@vueuse/core';
import { useI18n } from 'vue-i18n';
import {
  getZonedParts,
  normalizeLocale,
  resolveAccountTimezone,
} from 'dashboard/helper/scheduledMessages';
import Button from 'dashboard/components-next/button/Button.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import MonthPickerCalendar from './MonthPickerCalendar.vue';

const props = defineProps({
  modelValue: {
    type: String,
    default: '',
  },
  timezone: {
    type: String,
    default: 'UTC',
  },
  mode: {
    type: String,
    default: 'datetime',
    validator: value => ['datetime', 'date'].includes(value),
  },
  minDate: {
    type: String,
    default: '',
  },
  disabled: {
    type: Boolean,
    default: false,
  },
  triggerTestId: {
    type: String,
    default: 'schedule-picker-trigger',
  },
});

const emit = defineEmits(['update:modelValue']);

const { t, locale } = useI18n();

const TIME_SLOTS = Array.from({ length: 24 * 4 }, (_, index) => {
  const hours = String(Math.floor(index / 4)).padStart(2, '0');
  const minutes = String((index % 4) * 15).padStart(2, '0');
  return `${hours}:${minutes}`;
});

const pad2 = value => String(value).padStart(2, '0');

const rootRef = ref(null);
const triggerRef = ref(null);
const popoverRef = ref(null);
const timeListRef = ref(null);
const isOpen = ref(false);
const openUpward = ref(false);
const timeInputText = ref('');

const resolvedTimezone = computed(() => resolveAccountTimezone(props.timezone));
const resolvedLocale = computed(() => normalizeLocale(locale.value));
const isDateTimeMode = computed(() => props.mode === 'datetime');

const nowParts = computed(
  () =>
    getZonedParts(new Date(), resolvedTimezone.value) || {
      year: new Date().getUTCFullYear(),
      month: new Date().getUTCMonth() + 1,
      day: new Date().getUTCDate(),
      hour: new Date().getUTCHours(),
      minute: new Date().getUTCMinutes(),
    }
);

const todayDateKey = computed(
  () =>
    `${nowParts.value.year}-${pad2(nowParts.value.month)}-${pad2(nowParts.value.day)}`
);

const effectiveMinDate = computed(() => props.minDate || todayDateKey.value);

const parsedDatePart = computed(() => {
  if (!props.modelValue) return '';
  const match = props.modelValue.trim().match(/^(\d{4}-\d{2}-\d{2})/);
  return match ? match[1] : '';
});

const parsedTimePart = computed(() => {
  if (!isDateTimeMode.value || !props.modelValue) return '';
  const match = props.modelValue.trim().match(/[T ](\d{2}:\d{2})/);
  return match ? match[1] : '';
});

watch(
  parsedTimePart,
  nextTime => {
    timeInputText.value = nextTime || '';
  },
  { immediate: true }
);

const defaultFutureTime = () => {
  const totalMinutes = nowParts.value.hour * 60 + nowParts.value.minute + 15;
  const rounded = Math.ceil(totalMinutes / 15) * 15;
  if (rounded >= 24 * 60) return '09:00';
  return `${pad2(Math.floor(rounded / 60))}:${pad2(rounded % 60)}`;
};

const emitCombined = (datePart, timePart) => {
  if (!datePart) {
    emit('update:modelValue', '');
    return;
  }

  if (!isDateTimeMode.value) {
    emit('update:modelValue', datePart);
    return;
  }

  const safeTime = /^\d{2}:\d{2}$/.test(timePart)
    ? timePart
    : defaultFutureTime();
  emit('update:modelValue', `${datePart}T${safeTime}`);
};

const formatDisplayDate = dateKey => {
  const match = dateKey?.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return '';
  const date = new Date(
    Date.UTC(
      Number.parseInt(match[1], 10),
      Number.parseInt(match[2], 10) - 1,
      Number.parseInt(match[3], 10),
      12,
      0,
      0
    )
  );
  return new Intl.DateTimeFormat(resolvedLocale.value, {
    day: '2-digit',
    month: '2-digit',
    year: 'numeric',
    timeZone: 'UTC',
  }).format(date);
};

const formattedDateDisplay = computed(() =>
  formatDisplayDate(parsedDatePart.value)
);

const formattedSummary = computed(() => {
  if (!parsedDatePart.value) return '';
  const match = parsedDatePart.value.match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return '';
  const date = new Date(
    Date.UTC(
      Number.parseInt(match[1], 10),
      Number.parseInt(match[2], 10) - 1,
      Number.parseInt(match[3], 10),
      12,
      0,
      0
    )
  );
  const shortDate = new Intl.DateTimeFormat(resolvedLocale.value, {
    weekday: 'short',
    day: 'numeric',
    month: 'short',
    timeZone: 'UTC',
  }).format(date);
  return parsedTimePart.value
    ? `${shortDate} ${parsedTimePart.value}`
    : shortDate;
});

const isSlotInPast = slot => {
  if (!isDateTimeMode.value) return false;
  const activeDate = parsedDatePart.value || todayDateKey.value;
  if (activeDate !== todayDateKey.value) return false;
  const currentSlot = `${pad2(nowParts.value.hour)}:${pad2(nowParts.value.minute)}`;
  return slot <= currentSlot;
};

const closePopover = () => {
  isOpen.value = false;
};

onClickOutside(rootRef, closePopover);

const scrollActiveSlotIntoView = () => {
  if (!timeListRef.value) return;
  const target =
    timeListRef.value.querySelector('[data-active="true"]') ||
    timeListRef.value.querySelector('button:not([disabled])');
  target?.scrollIntoView?.({ block: 'center' });
};

const togglePopover = () => {
  if (props.disabled) return;
  isOpen.value = !isOpen.value;
  if (!isOpen.value) return;

  const rect = triggerRef.value?.getBoundingClientRect?.();
  if (rect && typeof window !== 'undefined') {
    const spaceBelow = window.innerHeight - rect.bottom;
    openUpward.value = spaceBelow < 360 && rect.top > 360;
  } else {
    openUpward.value = false;
  }

  nextTick(() => {
    scrollActiveSlotIntoView();
    popoverRef.value?.scrollIntoView?.({ block: 'nearest' });
  });
};

const onSelectCalendarDate = nextDateKey => {
  if (!isDateTimeMode.value) {
    emitCombined(nextDateKey, '');
    closePopover();
    return;
  }

  emitCombined(nextDateKey, parsedTimePart.value || defaultFutureTime());
};

const onSelectTimeSlot = slot => {
  if (props.disabled || isSlotInPast(slot)) return;
  timeInputText.value = slot;
  emitCombined(parsedDatePart.value || todayDateKey.value, slot);
};

const normalizeTimeInput = raw => {
  const digits = String(raw || '').replace(/[^\d:]/g, '');
  if (/^\d{4}$/.test(digits)) {
    return `${digits.slice(0, 2)}:${digits.slice(2, 4)}`;
  }
  return digits;
};

const isValidTimeString = value => {
  const match = value.match(/^(\d{2}):(\d{2})$/);
  if (!match) return false;
  const hour = Number.parseInt(match[1], 10);
  const minute = Number.parseInt(match[2], 10);
  return hour >= 0 && hour <= 23 && minute >= 0 && minute <= 59;
};

const onTimeInput = event => {
  const normalized = normalizeTimeInput(event.target.value).slice(0, 5);
  timeInputText.value = normalized;
  if (isValidTimeString(normalized)) {
    emitCombined(parsedDatePart.value || todayDateKey.value, normalized);
  }
};

const onTimeBlur = () => {
  const normalized = normalizeTimeInput(timeInputText.value).slice(0, 5);
  if (isValidTimeString(normalized)) {
    timeInputText.value = normalized;
    emitCombined(parsedDatePart.value || todayDateKey.value, normalized);
  } else {
    timeInputText.value = parsedTimePart.value || '';
  }
};
</script>

<template>
  <div
    ref="rootRef"
    class="relative w-full"
    @keydown.escape.stop="closePopover"
  >
    <button
      ref="triggerRef"
      type="button"
      :disabled="disabled"
      :aria-expanded="isOpen"
      :data-test="triggerTestId"
      class="flex h-10 w-full items-center justify-between gap-2 rounded-lg border bg-n-surface-1 px-3 text-sm text-n-slate-12 transition-colors focus:border-n-brand focus:outline-none disabled:cursor-not-allowed disabled:opacity-50"
      :class="
        isOpen ? 'border-n-brand ring-1 ring-n-brand/30' : 'border-n-weak'
      "
      @click="togglePopover"
    >
      <span
        v-if="formattedDateDisplay"
        class="flex items-center gap-2 tabular-nums"
      >
        <Icon
          icon="i-lucide-calendar"
          class="size-4 shrink-0 text-n-slate-10"
        />
        <span class="font-medium">{{ formattedDateDisplay }}</span>
        <template v-if="isDateTimeMode && parsedTimePart">
          <span class="size-1 rounded-full bg-n-slate-8" aria-hidden="true" />
          <Icon
            icon="i-lucide-clock"
            class="size-3.5 shrink-0 text-n-slate-10"
          />
          <span class="font-medium">{{ parsedTimePart }}</span>
        </template>
      </span>
      <span v-else class="flex items-center gap-2 text-n-slate-10">
        <Icon icon="i-lucide-calendar" class="size-4 shrink-0" />
        <span>
          {{
            isDateTimeMode
              ? t('SCHEDULED_MESSAGES.PICKER.SELECT_DATETIME')
              : t('SCHEDULED_MESSAGES.PICKER.SELECT_DATE')
          }}
        </span>
      </span>

      <Icon
        icon="i-lucide-chevron-down"
        class="size-4 shrink-0 text-n-slate-10 transition-transform duration-150"
        :class="{ 'rotate-180': isOpen }"
      />
    </button>

    <div
      v-if="isOpen"
      ref="popoverRef"
      data-test="schedule-picker-popover"
      class="absolute start-0 z-50 overflow-hidden rounded-2xl border border-n-weak bg-n-surface-2 shadow-xl"
      :class="[
        openUpward ? 'bottom-full mb-2' : 'top-full mt-2',
        isDateTimeMode ? 'w-full sm:w-[27.5rem]' : 'w-full sm:w-[17.5rem]',
      ]"
    >
      <div class="flex flex-col sm:flex-row">
        <div
          class="p-3.5"
          :class="isDateTimeMode ? 'sm:w-[16.75rem] shrink-0' : 'w-full'"
        >
          <MonthPickerCalendar
            :model-value="parsedDatePart"
            :timezone="resolvedTimezone"
            :min-date="effectiveMinDate"
            :disabled="disabled"
            @update:model-value="onSelectCalendarDate"
          />
        </div>

        <div
          v-if="isDateTimeMode"
          class="flex flex-col gap-2 border-t border-n-weak bg-n-alpha-1 p-3 sm:w-[10.75rem] sm:border-s sm:border-t-0"
        >
          <div
            class="flex items-center justify-between text-[11px] font-semibold text-n-slate-11"
          >
            <span>{{ t('SCHEDULED_MESSAGES.PICKER.TIME_LABEL') }}</span>
            <span class="font-normal text-n-slate-10">
              {{ t('SCHEDULED_MESSAGES.PICKER.EXACT_HINT') }}
            </span>
          </div>

          <input
            :value="timeInputText"
            type="text"
            inputmode="numeric"
            maxlength="5"
            :disabled="disabled"
            :placeholder="t('SCHEDULED_MESSAGES.PICKER.TIME_PLACEHOLDER')"
            data-test="schedule-time-input"
            class="h-8 w-full rounded-lg border border-n-weak bg-n-surface-1 px-2.5 text-center text-xs font-semibold tabular-nums text-n-slate-12 focus:border-n-brand focus:outline-none"
            @input="onTimeInput"
            @blur="onTimeBlur"
          />

          <div
            ref="timeListRef"
            data-test="schedule-time-slots"
            class="flex max-h-52 flex-col gap-0.5 overflow-y-auto rounded-lg border border-n-weak bg-n-surface-1 p-1"
          >
            <button
              v-for="slot in TIME_SLOTS"
              :key="slot"
              type="button"
              :disabled="disabled || isSlotInPast(slot)"
              :data-active="slot === parsedTimePart"
              :data-test="`time-slot-${slot}`"
              class="flex h-7 shrink-0 items-center justify-between rounded-md px-2.5 text-xs tabular-nums transition-colors"
              :class="{
                'bg-n-brand font-semibold text-white': slot === parsedTimePart,
                'text-n-slate-12 hover:bg-n-alpha-2 cursor-pointer':
                  slot !== parsedTimePart && !isSlotInPast(slot),
                'text-n-slate-8 opacity-35 cursor-not-allowed':
                  isSlotInPast(slot),
              }"
              @click="onSelectTimeSlot(slot)"
            >
              <span>{{ slot }}</span>
              <Icon
                v-if="slot === parsedTimePart"
                icon="i-lucide-check"
                class="size-3.5 shrink-0"
              />
            </button>
          </div>
        </div>
      </div>

      <div
        v-if="isDateTimeMode"
        class="flex items-center justify-between gap-2 border-t border-n-weak bg-n-alpha-1 px-3.5 py-2"
      >
        <span class="truncate text-xs text-n-slate-11 tabular-nums">
          {{ formattedSummary }}
        </span>
        <Button
          type="button"
          size="xs"
          :label="t('SCHEDULED_MESSAGES.PICKER.APPLY')"
          data-test="schedule-picker-apply"
          @click="closePopover"
        />
      </div>
    </div>
  </div>
</template>
