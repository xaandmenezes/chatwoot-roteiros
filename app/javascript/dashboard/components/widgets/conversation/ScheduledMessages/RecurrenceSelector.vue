<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import {
  RECURRENCE_FREQUENCIES,
  RECURRENCE_MONTHLY_TYPES,
  RECURRENCE_END_TYPES,
  defaultRecurrenceRule,
  getZonedDayOfMonth,
  getZonedWeekOfMonth,
  getZonedWeekday,
} from 'dashboard/helper/scheduledMessages';

const props = defineProps({
  enabled: {
    type: Boolean,
    default: false,
  },
  modelValue: {
    type: Object,
    default: () => ({}),
  },
  referenceDate: {
    type: [String, Number, Date],
    default: '',
  },
  timezone: {
    type: String,
    default: 'UTC',
  },
  disabled: {
    type: Boolean,
    default: false,
  },
  hideToggle: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['update:enabled', 'update:modelValue']);

const { t } = useI18n();

const WEEK_DAY_INDICES = [0, 1, 2, 3, 4, 5, 6];

const currentRule = computed(() => ({
  ...defaultRecurrenceRule(props.referenceDate || new Date(), props.timezone),
  ...props.modelValue,
}));

const frequencyLabels = computed(() => ({
  daily: t('SCHEDULED_MESSAGES.RECURRENCE.FREQUENCIES.DAILY'),
  weekly: t('SCHEDULED_MESSAGES.RECURRENCE.FREQUENCIES.WEEKLY'),
  monthly: t('SCHEDULED_MESSAGES.RECURRENCE.FREQUENCIES.MONTHLY'),
  yearly: t('SCHEDULED_MESSAGES.RECURRENCE.FREQUENCIES.YEARLY'),
}));

const unitLabels = computed(() => ({
  daily: t('SCHEDULED_MESSAGES.RECURRENCE.UNITS.DAILY'),
  weekly: t('SCHEDULED_MESSAGES.RECURRENCE.UNITS.WEEKLY'),
  monthly: t('SCHEDULED_MESSAGES.RECURRENCE.UNITS.MONTHLY'),
  yearly: t('SCHEDULED_MESSAGES.RECURRENCE.UNITS.YEARLY'),
}));

const weekDayLabels = computed(() => ({
  0: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.0'),
  1: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.1'),
  2: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.2'),
  3: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.3'),
  4: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.4'),
  5: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.5'),
  6: t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS.6'),
}));

const ordinalLabels = computed(() => ({
  1: t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.1'),
  2: t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.2'),
  3: t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.3'),
  4: t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.4'),
  5: t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.5'),
  '-1': t('SCHEDULED_MESSAGES.RECURRENCE.ORDINAL.-1'),
}));

const endTypeLabels = computed(() => ({
  never: t('SCHEDULED_MESSAGES.RECURRENCE.END_NEVER'),
  on_date: t('SCHEDULED_MESSAGES.RECURRENCE.END_ON_DATE'),
  after_count: t('SCHEDULED_MESSAGES.RECURRENCE.END_AFTER_COUNT'),
}));

const referenceDayOfMonth = computed(() =>
  getZonedDayOfMonth(props.referenceDate || new Date(), props.timezone)
);

const referenceWeekday = computed(() =>
  getZonedWeekday(props.referenceDate || new Date(), props.timezone)
);

const referenceWeekOfMonth = computed(() =>
  getZonedWeekOfMonth(props.referenceDate || new Date(), props.timezone)
);

const monthlyPatternLabels = computed(() => {
  const weekNum = currentRule.value.monthly_week ?? referenceWeekOfMonth.value;
  const weekdayNum =
    currentRule.value.monthly_weekday ?? referenceWeekday.value;
  return {
    day_of_month: t('SCHEDULED_MESSAGES.RECURRENCE.MONTHLY_DAY_OF_MONTH', {
      day: referenceDayOfMonth.value,
    }),
    day_of_week: t('SCHEDULED_MESSAGES.RECURRENCE.MONTHLY_DAY_OF_WEEK', {
      ordinal: ordinalLabels.value[String(weekNum)] || String(weekNum),
      weekday: weekDayLabels.value[weekdayNum] || '',
    }),
  };
});

const patchRule = updates => {
  emit('update:modelValue', {
    ...currentRule.value,
    ...updates,
  });
};

const toggleEnabled = value => {
  emit('update:enabled', value);
  if (value && (!props.modelValue || !props.modelValue.frequency)) {
    emit(
      'update:modelValue',
      defaultRecurrenceRule(props.referenceDate || new Date(), props.timezone)
    );
  }
};

const onFrequencyChange = event => {
  const frequency = event.target.value;
  const updates = { frequency };
  if (frequency === 'weekly' && !currentRule.value.week_days?.length) {
    updates.week_days = [referenceWeekday.value];
  }
  if (frequency === 'monthly') {
    updates.monthly_type = currentRule.value.monthly_type || 'day_of_month';
    updates.monthly_week =
      currentRule.value.monthly_week ?? referenceWeekOfMonth.value;
    updates.monthly_weekday =
      currentRule.value.monthly_weekday ?? referenceWeekday.value;
  }
  patchRule(updates);
};

const onIntervalInput = event => {
  const parsed = Number.parseInt(event.target.value, 10);
  patchRule({ interval: Number.isNaN(parsed) || parsed < 1 ? 1 : parsed });
};

const toggleWeekDay = day => {
  const existing = Array.isArray(currentRule.value.week_days)
    ? currentRule.value.week_days
    : [];
  const exists = existing.includes(day);
  if (exists && existing.length <= 1) return;
  const nextDays = exists
    ? existing.filter(d => d !== day)
    : [...existing, day].sort((a, b) => a - b);
  patchRule({ week_days: nextDays });
};

const onMonthlyTypeChange = monthlyType => {
  patchRule({
    monthly_type: monthlyType,
    monthly_week: currentRule.value.monthly_week ?? referenceWeekOfMonth.value,
    monthly_weekday:
      currentRule.value.monthly_weekday ?? referenceWeekday.value,
  });
};

const onEndTypeChange = endType => {
  patchRule({ end_type: endType });
};

const onEndDateInput = event => {
  patchRule({ end_date: event.target.value });
};

const onEndCountInput = event => {
  const parsed = Number.parseInt(event.target.value, 10);
  patchRule({ end_count: Number.isNaN(parsed) || parsed < 1 ? 1 : parsed });
};
</script>

<template>
  <div
    class="flex flex-col gap-3 rounded-lg border border-n-weak bg-n-alpha-1 p-3"
  >
    <div
      v-if="!hideToggle"
      class="flex items-center justify-between gap-3 min-w-0"
    >
      <div class="flex flex-col gap-0.5 min-w-0">
        <span class="text-sm font-medium text-n-slate-12">
          {{ t('SCHEDULED_MESSAGES.RECURRENCE.ENABLE_LABEL') }}
        </span>
        <span class="text-xs text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.RECURRENCE.ENABLE_HINT') }}
        </span>
      </div>
      <Switch
        :model-value="enabled"
        :disabled="disabled"
        data-test="recurrence-toggle"
        @update:model-value="toggleEnabled"
      />
    </div>

    <div v-if="enabled" class="flex flex-col gap-3 border-t border-n-weak pt-3">
      <div class="grid grid-cols-1 gap-3 sm:grid-cols-2">
        <label class="flex flex-col gap-1 text-xs font-medium text-n-slate-11">
          <span>{{ t('SCHEDULED_MESSAGES.RECURRENCE.FREQUENCY_LABEL') }}</span>
          <select
            :value="currentRule.frequency"
            :disabled="disabled"
            data-test="recurrence-frequency"
            class="h-9 w-full rounded-lg border border-n-weak bg-n-surface-1 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
            @change="onFrequencyChange"
          >
            <option
              v-for="frequency in RECURRENCE_FREQUENCIES"
              :key="frequency"
              :value="frequency"
            >
              {{ frequencyLabels[frequency] }}
            </option>
          </select>
        </label>

        <label class="flex flex-col gap-1 text-xs font-medium text-n-slate-11">
          <span>{{ t('SCHEDULED_MESSAGES.RECURRENCE.INTERVAL_LABEL') }}</span>
          <div class="flex items-center gap-2">
            <input
              :value="currentRule.interval"
              type="number"
              min="1"
              :disabled="disabled"
              data-test="recurrence-interval"
              class="h-9 w-20 rounded-lg border border-n-weak bg-n-surface-1 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              @input="onIntervalInput"
            />
            <span class="text-xs text-n-slate-11">
              {{ unitLabels[currentRule.frequency] }}
            </span>
          </div>
        </label>
      </div>

      <div
        v-if="currentRule.frequency === 'weekly'"
        class="flex flex-col gap-1.5"
      >
        <span class="text-xs font-medium text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.RECURRENCE.WEEK_DAYS_LABEL') }}
        </span>
        <div class="flex flex-wrap gap-1.5">
          <button
            v-for="day in WEEK_DAY_INDICES"
            :key="day"
            type="button"
            :disabled="disabled"
            :aria-pressed="Boolean(currentRule.week_days?.includes(day))"
            :data-test="`recurrence-weekday-${day}`"
            class="rounded-md px-2.5 py-1 text-xs font-medium outline outline-1 transition-colors"
            :class="
              currentRule.week_days?.includes(day)
                ? 'bg-n-brand text-white outline-n-brand'
                : 'bg-n-surface-1 text-n-slate-12 outline-n-weak hover:bg-n-alpha-2'
            "
            @click="toggleWeekDay(day)"
          >
            {{ weekDayLabels[day] }}
          </button>
        </div>
      </div>

      <div
        v-if="currentRule.frequency === 'monthly'"
        class="flex flex-col gap-1.5"
      >
        <span class="text-xs font-medium text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.RECURRENCE.MONTHLY_TYPE_LABEL') }}
        </span>
        <div class="flex flex-col gap-1.5">
          <label
            v-for="monthlyType in RECURRENCE_MONTHLY_TYPES"
            :key="monthlyType"
            class="flex items-center gap-2 text-xs text-n-slate-12 cursor-pointer"
          >
            <input
              type="radio"
              name="recurrence-monthly-type"
              :value="monthlyType"
              :checked="currentRule.monthly_type === monthlyType"
              :disabled="disabled"
              :data-test="`recurrence-monthly-${monthlyType}`"
              @change="onMonthlyTypeChange(monthlyType)"
            />
            <span>{{ monthlyPatternLabels[monthlyType] }}</span>
          </label>
        </div>
      </div>

      <div class="flex flex-col gap-2">
        <span class="text-xs font-medium text-n-slate-11">
          {{ t('SCHEDULED_MESSAGES.RECURRENCE.END_LABEL') }}
        </span>
        <div class="flex flex-wrap gap-3">
          <label
            v-for="endType in RECURRENCE_END_TYPES"
            :key="endType"
            class="flex items-center gap-1.5 text-xs text-n-slate-12 cursor-pointer"
          >
            <input
              type="radio"
              name="recurrence-end-type"
              :value="endType"
              :checked="currentRule.end_type === endType"
              :disabled="disabled"
              :data-test="`recurrence-end-${endType}`"
              @change="onEndTypeChange(endType)"
            />
            <span>{{ endTypeLabels[endType] }}</span>
          </label>
        </div>

        <label
          v-if="currentRule.end_type === 'on_date'"
          class="flex flex-col gap-1 text-xs font-medium text-n-slate-11"
        >
          <span>{{ t('SCHEDULED_MESSAGES.RECURRENCE.END_DATE_LABEL') }}</span>
          <input
            :value="currentRule.end_date"
            type="date"
            :disabled="disabled"
            data-test="recurrence-end-date"
            class="h-9 w-full rounded-lg border border-n-weak bg-n-surface-1 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none sm:w-52"
            @input="onEndDateInput"
          />
        </label>

        <label
          v-if="currentRule.end_type === 'after_count'"
          class="flex flex-col gap-1 text-xs font-medium text-n-slate-11"
        >
          <span>{{ t('SCHEDULED_MESSAGES.RECURRENCE.END_COUNT_LABEL') }}</span>
          <input
            :value="currentRule.end_count"
            type="number"
            min="1"
            :disabled="disabled"
            data-test="recurrence-end-count"
            class="h-9 w-28 rounded-lg border border-n-weak bg-n-surface-1 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
            @input="onEndCountInput"
          />
        </label>
      </div>
    </div>
  </div>
</template>
