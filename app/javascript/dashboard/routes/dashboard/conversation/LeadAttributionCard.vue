<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import psrAttributionAPI from 'dashboard/api/psrAttribution';
import Spinner from 'dashboard/components-next/spinner/Spinner.vue';
import NextButton from 'dashboard/components-next/button/Button.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
});

const CONFIDENCE_COLORS = Object.freeze({
  99: 'teal',
  95: 'teal',
  85: 'blue',
  65: 'amber',
  55: 'ruby',
});

const METHOD_COLORS = Object.freeze({
  ref_code: 'teal',
  ad_payload: 'blue',
  attribution_rule: 'iris',
  temporal_window: 'amber',
  tag_map: 'slate',
});

const JOURNEY_DOT_CLASSES = Object.freeze({
  first_touch: 'bg-n-iris-9',
  click: 'bg-n-blue-9',
  whatsapp_entry: 'bg-n-teal-9',
  stage_transition: 'bg-n-amber-9',
  touch: 'bg-n-slate-9',
});

const { t, locale } = useI18n();
const { run, abort, isPending } = useAbortableRequest();

const attributionPayload = ref(null);
const hasError = ref(false);
let latestRequestId = 0;

const isBlank = value =>
  value === null || value === undefined || String(value).trim() === '';

const getConfidenceColor = confidence => {
  const numeric = Number(confidence);
  if (CONFIDENCE_COLORS[numeric]) return CONFIDENCE_COLORS[numeric];
  if (numeric >= 90) return 'teal';
  if (numeric >= 75) return 'blue';
  if (numeric >= 60) return 'amber';
  return 'ruby';
};

const formatClickDuration = seconds => {
  if (isBlank(seconds)) return '';
  const total = Math.floor(Number(seconds));
  if (!Number.isFinite(total) || total < 0) return '';
  if (total < 60) return `${total}s`;

  const minutes = Math.floor(total / 60);
  const remainingSeconds = total % 60;
  if (total < 3600) {
    return remainingSeconds > 0
      ? `${minutes}m ${remainingSeconds}s`
      : `${minutes}m`;
  }

  const hours = Math.floor(total / 3600);
  const remainingMinutes = Math.floor((total % 3600) / 60);
  if (total < 86400) {
    return remainingMinutes > 0
      ? `${hours}h ${remainingMinutes}m`
      : `${hours}h`;
  }

  const days = Math.floor(total / 86400);
  const remainingHours = Math.floor((total % 86400) / 3600);
  return remainingHours > 0 ? `${days}d ${remainingHours}h` : `${days}d`;
};

const resolvedLocale = computed(() => {
  const rawLocale = locale?.value;
  if (!rawLocale) return 'pt-BR';
  const normalized = rawLocale.replace(/_/g, '-');
  return Intl.DateTimeFormat.supportedLocalesOf([normalized]).length
    ? normalized
    : 'en';
});

const formatTimestamp = isoString => {
  if (isBlank(isoString)) return '';
  const parsed = new Date(isoString);
  if (Number.isNaN(parsed.getTime())) return String(isoString);

  return new Intl.DateTimeFormat(resolvedLocale.value, {
    day: '2-digit',
    month: '2-digit',
    hour: '2-digit',
    minute: '2-digit',
  }).format(parsed);
};

const attribution = computed(
  () => attributionPayload.value?.attribution || null
);

const journeySteps = computed(() => {
  const rawSteps = attributionPayload.value?.journey;
  return Array.isArray(rawSteps) ? rawSteps : [];
});

const methodLabels = computed(() => ({
  ref_code: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.REF_CODE'),
  ad_payload: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.AD_PAYLOAD'),
  attribution_rule: t(
    'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.ATTRIBUTION_RULE'
  ),
  temporal_window: t(
    'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.TEMPORAL_WINDOW'
  ),
  tag_map: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.TAG_MAP'),
}));

const methodBadge = computed(() => {
  const method = attribution.value?.resolution_method;
  if (isBlank(method)) return null;

  return {
    label:
      methodLabels.value[method] ||
      method ||
      t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.METHODS.UNKNOWN'),
    color: METHOD_COLORS[method] || 'slate',
  };
});

const confidenceBadge = computed(() => {
  const confidence = attribution.value?.confidence;
  if (isBlank(confidence)) return null;

  return {
    label: `${confidence}%`,
    title: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.CONFIDENCE_LABEL', {
      confidence,
    }),
    color: getConfidenceColor(confidence),
  };
});

const attributionFields = computed(() => {
  const data = attribution.value;
  if (!data) return [];

  const campaignValue = !isBlank(data.campaign_label)
    ? data.campaign_label
    : data.utm_campaign;
  const campaignSubValue =
    !isBlank(data.campaign_label) &&
    !isBlank(data.utm_campaign) &&
    data.utm_campaign !== data.campaign_label
      ? data.utm_campaign
      : '';

  const firstTouchOrigin =
    !isBlank(data.first_touch?.origin_label) &&
    data.first_touch.origin_label !== data.origin_label
      ? data.first_touch.origin_label
      : '';

  const candidates = [
    {
      key: 'origin',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.ORIGIN'),
      value: data.origin_label,
    },
    {
      key: 'first_touch',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.FIRST_TOUCH'),
      value: firstTouchOrigin,
    },
    {
      key: 'route',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.ROUTE'),
      value: data.route_name,
    },
    {
      key: 'campaign',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.CAMPAIGN'),
      value: campaignValue,
      subValue: campaignSubValue,
    },
    {
      key: 'content',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.CONTENT'),
      value: data.content_label,
    },
    {
      key: 'tour',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.TOUR'),
      value: data.passeio,
    },
    {
      key: 'travel_month',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.TRAVEL_MONTH'),
      value: data.travel_month,
    },
    {
      key: 'landing_path',
      label: t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.LANDING_PATH'),
      value: data.landing_path,
    },
    {
      key: 'click_to_whatsapp',
      label: t(
        'CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.FIELDS.CLICK_TO_WHATSAPP'
      ),
      value: formatClickDuration(data.click_to_message_seconds),
    },
  ];

  return candidates.filter(item => !isBlank(item.value));
});

const fetchAttribution = async () => {
  const targetConversationId = props.conversationId;
  latestRequestId += 1;
  const requestId = latestRequestId;
  hasError.value = false;
  attributionPayload.value = null;

  if (isBlank(targetConversationId)) {
    abort();
    return;
  }

  try {
    const response = await run(signal =>
      psrAttributionAPI.get(targetConversationId, { signal })
    );
    if (requestId !== latestRequestId || !response) return;
    attributionPayload.value = response.data || { attribution: null };
  } catch {
    if (requestId !== latestRequestId) return;
    hasError.value = true;
  }
};

watch(
  () => props.conversationId,
  () => {
    fetchAttribution();
  },
  { immediate: true }
);
</script>

<template>
  <div class="flex flex-col gap-3 p-3 text-sm text-n-slate-12">
    <div
      v-if="isPending"
      class="flex items-center justify-center gap-2 py-4 text-xs text-n-slate-11"
      role="status"
    >
      <Spinner :size="18" />
      <span>{{ t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.LOADING') }}</span>
    </div>

    <div
      v-else-if="hasError"
      class="flex flex-col items-start gap-2 rounded-lg bg-n-ruby-2 p-2.5 text-xs text-n-ruby-11"
      role="alert"
    >
      <p class="m-0">
        {{ t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.ERROR') }}
      </p>
      <NextButton
        faded
        xs
        color="ruby"
        icon="i-lucide-refresh-cw"
        :label="t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.RETRY')"
        @click="fetchAttribution"
      />
    </div>

    <div
      v-else-if="!attribution"
      class="rounded-lg bg-n-alpha-1 px-3 py-2.5 text-xs text-n-slate-11"
    >
      <p class="m-0">
        {{ t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.EMPTY') }}
      </p>
    </div>

    <template v-else>
      <div class="flex flex-wrap items-center gap-1.5">
        <NextLabel
          v-if="methodBadge"
          compact
          :label="methodBadge.label"
          :color="methodBadge.color"
        />
        <span
          v-if="confidenceBadge"
          :title="confidenceBadge.title"
          class="inline-flex"
        >
          <NextLabel
            compact
            :label="confidenceBadge.label"
            :color="confidenceBadge.color"
          />
        </span>
        <NextLabel
          v-if="attribution.sticky_hit"
          compact
          :label="t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.STICKY_5D')"
          color="iris"
        />
        <NextLabel
          v-if="!isBlank(attribution.ref_code)"
          compact
          :label="
            t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.REF_BADGE', {
              code: attribution.ref_code,
            })
          "
          color="slate"
        />
        <NextLabel
          v-if="
            attribution.resolution_method === 'ref_code' &&
            attribution.ref_code_verified === false
          "
          compact
          :label="t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.UNVERIFIED_REF')"
          color="amber"
        />
      </div>

      <dl
        v-if="attributionFields.length"
        class="m-0 grid grid-cols-1 gap-2 rounded-lg bg-n-alpha-1 p-2.5"
      >
        <div
          v-for="field in attributionFields"
          :key="field.key"
          class="flex flex-col gap-0.5 min-w-0"
        >
          <dt class="text-[11px] font-medium text-n-slate-10">
            {{ field.label }}
          </dt>
          <dd class="m-0 text-xs font-medium text-n-slate-12 break-words">
            {{ field.value }}
          </dd>
          <dd
            v-if="field.subValue"
            class="m-0 text-[11px] text-n-slate-10 break-all"
          >
            {{ field.subValue }}
          </dd>
        </div>
      </dl>

      <section
        v-if="journeySteps.length"
        class="flex flex-col gap-2 border-t border-n-weak pt-2.5"
      >
        <h4 class="m-0 text-xs font-semibold text-n-slate-11">
          {{ t('CONVERSATION_SIDEBAR.LEAD_ATTRIBUTION.JOURNEY.TITLE') }}
        </h4>
        <ol
          class="m-0 flex flex-col gap-2.5 border-s border-n-weak ms-1.5 ps-3 list-none"
        >
          <li
            v-for="(step, index) in journeySteps"
            :key="`${step.kind}-${step.at}-${index}`"
            class="relative flex flex-col gap-0.5"
          >
            <span
              class="absolute -start-[17px] top-1.5 size-2 rounded-full ring-2 ring-n-background"
              :class="JOURNEY_DOT_CLASSES[step.kind] || 'bg-n-slate-8'"
              aria-hidden="true"
            />
            <div class="flex items-baseline justify-between gap-2 min-w-0">
              <span class="text-xs font-medium text-n-slate-12 break-words">
                {{ step.label }}
              </span>
              <time
                v-if="!isBlank(step.at)"
                :datetime="step.at"
                class="shrink-0 text-[11px] text-n-slate-10"
              >
                {{ formatTimestamp(step.at) }}
              </time>
            </div>
            <p
              v-if="!isBlank(step.detail)"
              class="m-0 text-[11px] text-n-slate-11 break-words"
            >
              {{ step.detail }}
            </p>
          </li>
        </ol>
      </section>
    </template>
  </div>
</template>
