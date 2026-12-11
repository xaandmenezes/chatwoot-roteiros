<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useLocale } from 'shared/composables/useLocale';
import { buildTravelDateParts } from 'dashboard/helper/travelDates';

const props = defineProps({
  customAttributes: {
    type: Object,
    default: () => ({}),
  },
  variant: {
    type: String,
    default: 'panel',
    validator: value => ['header', 'panel'].includes(value),
  },
});

const { t } = useI18n();
const { resolvedLocale } = useLocale();

const isHeader = computed(() => props.variant === 'header');

const parts = computed(() =>
  buildTravelDateParts(props.customAttributes, resolvedLocale.value, {
    compact: isHeader.value,
  })
);

const displayText = computed(() => {
  if (!parts.value) return '';

  if (isHeader.value) {
    if (parts.value.kind === 'range') {
      return `${parts.value.startText} – ${parts.value.endText}`;
    }
    if (parts.value.kind === 'start') {
      return t('CONTACT_PANEL.TRAVEL_DATES.HEADER_ARRIVAL_ONLY', {
        date: parts.value.startText,
      });
    }
    return t('CONTACT_PANEL.TRAVEL_DATES.HEADER_DEPARTURE_ONLY', {
      date: parts.value.endText,
    });
  }

  if (parts.value.kind === 'range') {
    return t('CONTACT_PANEL.TRAVEL_DATES.RANGE', {
      start: parts.value.startText,
      end: parts.value.endText,
    });
  }
  if (parts.value.kind === 'start') {
    return t('CONTACT_PANEL.TRAVEL_DATES.ARRIVAL_ONLY', {
      date: parts.value.startText,
    });
  }
  return t('CONTACT_PANEL.TRAVEL_DATES.DEPARTURE_ONLY', {
    date: parts.value.endText,
  });
});

const tooltipText = computed(() => {
  if (!parts.value) return '';

  const segments = [];
  if (parts.value.fullStartText) {
    segments.push(
      `${t('CONTACT_PANEL.TRAVEL_DATES.ARRIVAL_LABEL')}: ${parts.value.fullStartText}`
    );
  }
  if (parts.value.fullEndText) {
    segments.push(
      `${t('CONTACT_PANEL.TRAVEL_DATES.DEPARTURE_LABEL')}: ${parts.value.fullEndText}`
    );
  }
  return segments.join(' • ');
});

const variantClass = computed(() =>
  isHeader.value
    ? 'gap-1 shrink-0 max-w-48 px-1.5 py-0.5 leading-tight'
    : 'gap-1.5 max-w-full px-2 py-0.5'
);

const iconSizeClass = computed(() => (isHeader.value ? 'size-3' : 'size-3.5'));
</script>

<template>
  <span
    v-tooltip.top="tooltipText"
    :aria-label="tooltipText"
    data-testid="contact-travel-dates"
    class="inline-flex items-center rounded-md bg-n-alpha-2 text-xs font-medium text-n-slate-12"
    :class="variantClass"
  >
    <span
      class="i-lucide-calendar-days shrink-0 text-n-slate-11"
      :class="iconSizeClass"
      aria-hidden="true"
    />
    <span class="truncate">{{ displayText }}</span>
  </span>
</template>
