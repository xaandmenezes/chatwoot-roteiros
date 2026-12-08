<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import {
  getZonedParts,
  normalizeLocale,
  resolveAccountTimezone,
} from 'dashboard/helper/scheduledMessages';
import Icon from 'dashboard/components-next/icon/Icon.vue';

const props = defineProps({
  modelValue: {
    type: String,
    default: '',
  },
  timezone: {
    type: String,
    default: 'UTC',
  },
  minDate: {
    type: String,
    default: '',
  },
  disabled: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['update:modelValue']);

const { t, locale } = useI18n();

const pad2 = value => String(value).padStart(2, '0');
const formatDateKey = (year, month, day) =>
  `${year}-${pad2(month)}-${pad2(day)}`;

const parseDateKey = value => {
  if (!value || typeof value !== 'string') return null;
  const match = value.trim().match(/^(\d{4})-(\d{2})-(\d{2})$/);
  if (!match) return null;
  const year = Number.parseInt(match[1], 10);
  const month = Number.parseInt(match[2], 10);
  const day = Number.parseInt(match[3], 10);
  const check = new Date(Date.UTC(year, month - 1, day));
  if (
    check.getUTCFullYear() !== year ||
    check.getUTCMonth() !== month - 1 ||
    check.getUTCDate() !== day
  ) {
    return null;
  }
  return { year, month, day };
};

const resolvedTimezone = computed(() => resolveAccountTimezone(props.timezone));
const resolvedLocale = computed(() => normalizeLocale(locale.value));

const todayParts = computed(
  () =>
    getZonedParts(new Date(), resolvedTimezone.value) || {
      year: new Date().getUTCFullYear(),
      month: new Date().getUTCMonth() + 1,
      day: new Date().getUTCDate(),
    }
);

const todayKey = computed(() =>
  formatDateKey(
    todayParts.value.year,
    todayParts.value.month,
    todayParts.value.day
  )
);

const selectedParts = computed(() => parseDateKey(props.modelValue));
const minDateParts = computed(() => parseDateKey(props.minDate));

const viewYear = ref(selectedParts.value?.year || todayParts.value.year);
const viewMonth = ref(selectedParts.value?.month || todayParts.value.month);

watch(
  () => props.modelValue,
  nextValue => {
    const parsed = parseDateKey(nextValue);
    if (!parsed) return;
    viewYear.value = parsed.year;
    viewMonth.value = parsed.month;
  }
);

const monthLabel = computed(() => {
  const formatter = new Intl.DateTimeFormat(resolvedLocale.value, {
    month: 'long',
    year: 'numeric',
    timeZone: 'UTC',
  });
  return formatter.format(
    new Date(Date.UTC(viewYear.value, viewMonth.value - 1, 15))
  );
});

const weekdayLabels = computed(() => {
  const formatter = new Intl.DateTimeFormat(resolvedLocale.value, {
    weekday: 'narrow',
    timeZone: 'UTC',
  });
  // 2026-11-01 is a Sunday
  return Array.from({ length: 7 }, (_, index) =>
    formatter.format(new Date(Date.UTC(2026, 10, 1 + index)))
  );
});

const canGoPreviousMonth = computed(() => {
  if (!minDateParts.value) return true;
  if (viewYear.value > minDateParts.value.year) return true;
  return (
    viewYear.value === minDateParts.value.year &&
    viewMonth.value > minDateParts.value.month
  );
});

const cells = computed(() => {
  const firstDayOfWeek = new Date(
    Date.UTC(viewYear.value, viewMonth.value - 1, 1)
  ).getUTCDay();
  const daysInMonth = new Date(
    Date.UTC(viewYear.value, viewMonth.value, 0)
  ).getUTCDate();

  const items = [];
  for (let i = 0; i < firstDayOfWeek; i += 1) {
    items.push({ key: `empty-${i}`, empty: true });
  }

  for (let day = 1; day <= daysInMonth; day += 1) {
    const dateKey = formatDateKey(viewYear.value, viewMonth.value, day);
    const isPast = Boolean(props.minDate && dateKey < props.minDate);
    items.push({
      key: dateKey,
      day,
      dateKey,
      empty: false,
      isToday: dateKey === todayKey.value,
      isSelected: dateKey === props.modelValue,
      isDisabled: props.disabled || isPast,
    });
  }

  return items;
});

const shiftMonth = delta => {
  if (props.disabled) return;
  if (delta < 0 && !canGoPreviousMonth.value) return;

  const next = new Date(
    Date.UTC(viewYear.value, viewMonth.value - 1 + delta, 1)
  );
  viewYear.value = next.getUTCFullYear();
  viewMonth.value = next.getUTCMonth() + 1;
};

const selectDay = cell => {
  if (cell.empty || cell.isDisabled) return;
  emit('update:modelValue', cell.dateKey);
};
</script>

<template>
  <div class="select-none" data-test="month-picker-calendar">
    <div class="mb-3 flex items-center justify-between">
      <button
        type="button"
        :aria-label="t('SCHEDULED_MESSAGES.PICKER.PREVIOUS_MONTH')"
        :disabled="disabled || !canGoPreviousMonth"
        data-test="calendar-prev-month"
        class="flex size-8 items-center justify-center rounded-lg text-n-slate-11 transition-colors hover:bg-n-alpha-2 disabled:cursor-not-allowed disabled:opacity-35"
        @click="shiftMonth(-1)"
      >
        <Icon icon="i-lucide-chevron-left" class="size-4" />
      </button>

      <span
        class="text-sm font-semibold capitalize text-n-slate-12"
        data-test="calendar-month-label"
      >
        {{ monthLabel }}
      </span>

      <button
        type="button"
        :aria-label="t('SCHEDULED_MESSAGES.PICKER.NEXT_MONTH')"
        :disabled="disabled"
        data-test="calendar-next-month"
        class="flex size-8 items-center justify-center rounded-lg text-n-slate-11 transition-colors hover:bg-n-alpha-2 disabled:cursor-not-allowed disabled:opacity-35"
        @click="shiftMonth(1)"
      >
        <Icon icon="i-lucide-chevron-right" class="size-4" />
      </button>
    </div>

    <div
      class="mb-1.5 grid grid-cols-7 text-center text-[10px] font-semibold uppercase text-n-slate-10"
    >
      <span v-for="(label, index) in weekdayLabels" :key="`${label}-${index}`">
        {{ label }}
      </span>
    </div>

    <div class="grid grid-cols-7 gap-y-1">
      <template v-for="cell in cells" :key="cell.key">
        <span v-if="cell.empty" class="h-8" />
        <button
          v-else
          type="button"
          :disabled="cell.isDisabled"
          :aria-pressed="cell.isSelected"
          :data-test="`calendar-day-${cell.dateKey}`"
          class="mx-auto flex size-8 items-center justify-center rounded-full text-xs tabular-nums transition-all duration-150"
          :class="{
            'bg-n-brand font-semibold text-white': cell.isSelected,
            'ring-1 ring-n-brand/60 font-semibold text-n-blue-11 hover:bg-n-alpha-2':
              cell.isToday && !cell.isSelected && !cell.isDisabled,
            'text-n-slate-12 hover:bg-n-alpha-2 cursor-pointer active:scale-95':
              !cell.isSelected && !cell.isToday && !cell.isDisabled,
            'text-n-slate-8 opacity-35 cursor-not-allowed': cell.isDisabled,
          }"
          @click="selectDay(cell)"
        >
          {{ cell.day }}
        </button>
      </template>
    </div>
  </div>
</template>
