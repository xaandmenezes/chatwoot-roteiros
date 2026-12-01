<script setup>
import { computed } from 'vue';

const props = defineProps({
  label: {
    type: String,
    required: true,
  },
  value: {
    type: String,
    required: true,
  },
  infoText: {
    type: String,
    required: true,
  },
  subtitle: {
    type: String,
    default: '',
  },
  delta: {
    type: Number,
    default: null,
  },
  deltaLabel: {
    type: String,
    default: '',
  },
  meterValue: {
    type: Number,
    default: null,
  },
  meterLabel: {
    type: String,
    default: '',
  },
  highlight: {
    type: Boolean,
    default: false,
  },
  disabled: {
    type: Boolean,
    default: false,
  },
});

const hasDelta = computed(() => typeof props.delta === 'number');

const formattedDelta = computed(() => {
  if (!hasDelta.value) return '—';
  const rounded = Number(props.delta.toFixed(1));
  if (rounded > 0) return `▲ +${rounded}%`;
  if (rounded < 0) return `▼ ${rounded}%`;
  return '0%';
});

const deltaBadgeClass = computed(() => {
  if (!hasDelta.value || props.delta === 0) {
    return 'bg-n-slate-3 text-n-slate-11';
  }
  return props.delta > 0
    ? 'bg-n-teal-3 text-n-teal-11'
    : 'bg-n-ruby-3 text-n-ruby-11';
});

const hasMeter = computed(() => typeof props.meterValue === 'number');

const clampedMeter = computed(() => {
  if (!hasMeter.value) return 0;
  return Math.min(Math.max(Number(props.meterValue) || 0, 0), 100);
});
</script>

<template>
  <div
    data-test-id="funnel-kpi-card"
    class="flex flex-col justify-between gap-2 rounded-xl p-4 outline outline-1"
    :class="[
      highlight
        ? 'bg-n-teal-2 outline-n-teal-6'
        : 'bg-n-solid-2 outline-n-container',
      disabled ? 'grayscale pointer-events-none opacity-40' : '',
    ]"
  >
    <div class="flex items-start justify-between gap-2">
      <h3 class="m-0 flex items-center text-sm font-medium text-n-slate-11">
        <span data-test-id="funnel-kpi-label">{{ label }}</span>
        <fluent-icon
          v-tooltip="infoText"
          data-test-id="funnel-kpi-info"
          size="14"
          icon="info"
          class="mx-1 mt-0.5 shrink-0 text-n-slate-11"
        />
      </h3>
      <span
        v-tooltip="deltaLabel"
        data-test-id="funnel-kpi-delta"
        class="inline-flex shrink-0 items-center rounded-md px-1.5 py-0.5 text-xs font-medium tabular-nums"
        :class="deltaBadgeClass"
      >
        {{ formattedDelta }}
      </span>
    </div>

    <div class="flex items-baseline justify-between gap-2">
      <p
        data-test-id="funnel-kpi-value"
        class="m-0 text-2xl font-semibold tabular-nums text-n-slate-12"
      >
        {{ value }}
      </p>
      <span
        v-if="subtitle"
        data-test-id="funnel-kpi-subtitle"
        class="truncate text-xs text-n-slate-11"
      >
        {{ subtitle }}
      </span>
    </div>

    <div
      v-if="hasMeter"
      role="meter"
      :aria-label="meterLabel || label"
      :aria-valuenow="clampedMeter"
      aria-valuemin="0"
      aria-valuemax="100"
      data-test-id="funnel-kpi-meter"
      class="mt-1"
    >
      <svg
        viewBox="0 0 100 6"
        preserveAspectRatio="none"
        class="h-1.5 w-full overflow-hidden rounded-full"
        aria-hidden="true"
      >
        <rect x="0" y="0" width="100" height="6" class="fill-n-slate-4" />
        <rect
          x="0"
          y="0"
          :width="clampedMeter"
          height="6"
          class="fill-n-teal-9"
        />
      </svg>
    </div>
  </div>
</template>
