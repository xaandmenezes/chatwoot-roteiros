<script setup>
import { computed, onMounted, reactive, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'vuex';
import ApiClient from 'dashboard/api/ApiClient';
import { useAccount } from 'dashboard/composables/useAccount';
import NextButton from 'dashboard/components-next/button/Button.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';

const FEATURE_KEYS = ['composer', 'travel_dates', 'copilot', 'recap'];
const DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT = 150;
const MIN_RECAP_DAILY_ACCOUNT_LIMIT = 1;
const MAX_RECAP_DAILY_ACCOUNT_LIMIT = 5000;
const DEFAULT_PROVIDER_TYPES = [
  'openai_compatible',
  'openai',
  'gemini',
  'anthropic',
];
const DEFAULT_REASONING_EFFORTS = [
  'none',
  'minimal',
  'low',
  'medium',
  'high',
  'xhigh',
  'max',
];
const FALLBACK_BASE_URLS = {
  openai_compatible: '',
  openai: 'https://api.openai.com/v1',
  gemini: 'https://generativelanguage.googleapis.com/v1beta',
  anthropic: 'https://api.anthropic.com',
};
const MASKED_KEY_PLACEHOLDER = '••••••••••••••••';

const api = new ApiClient('integrations/psr_ai_settings', {
  accountScoped: true,
});
const { accountId } = useAccount();
const { t } = useI18n();
const store = useStore();

const providers = ref([]);
const unreadableProviderIds = ref([]);
const providerTypes = ref([...DEFAULT_PROVIDER_TYPES]);
const reasoningEfforts = ref([...DEFAULT_REASONING_EFFORTS]);
const defaultBaseUrls = ref({ ...FALLBACK_BASE_URLS });
const routing = reactive({
  composer: {
    provider_id: '',
    model: '',
    reasoning_effort: '',
    fallback_provider_id: '',
    fallback_model: '',
    fallback_reasoning_effort: '',
  },
  travel_dates: {
    provider_id: '',
    model: '',
    reasoning_effort: '',
    fallback_provider_id: '',
    fallback_model: '',
    fallback_reasoning_effort: '',
  },
  copilot: {
    provider_id: '',
    model: '',
    reasoning_effort: '',
    fallback_provider_id: '',
    fallback_model: '',
    fallback_reasoning_effort: '',
  },
  recap: {
    provider_id: '',
    model: '',
    reasoning_effort: '',
    fallback_provider_id: '',
    fallback_model: '',
    fallback_reasoning_effort: '',
  },
});
const automation = reactive({
  auto_travel_dates_enabled: false,
  auto_recap_enabled: false,
  recap_daily_account_limit: DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT,
});

const initialLoading = ref(true);
const busy = ref(false);
const statusMessage = ref('');
const statusError = ref(false);
const testingById = reactive({});
const testResultsById = reactive({});
const currentContext = computed(() => accountId.value);

const generateUuid = () => {
  if (typeof globalThis.crypto?.randomUUID === 'function') {
    return globalThis.crypto.randomUUID();
  }
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, char => {
    const rand = Math.floor(Math.random() * 16);
    const val = char === 'x' ? rand : (rand % 4) + 8;
    return val.toString(16);
  });
};

const providerTypeLabels = computed(() => ({
  openai_compatible: t('PSR_AI.PROVIDER_TYPES.openai_compatible'),
  openai: t('PSR_AI.PROVIDER_TYPES.openai'),
  gemini: t('PSR_AI.PROVIDER_TYPES.gemini'),
  anthropic: t('PSR_AI.PROVIDER_TYPES.anthropic'),
}));

const reasoningEffortLabels = computed(() => ({
  none: t('PSR_AI.REASONING_EFFORT_OPTIONS.none'),
  minimal: t('PSR_AI.REASONING_EFFORT_OPTIONS.minimal'),
  low: t('PSR_AI.REASONING_EFFORT_OPTIONS.low'),
  medium: t('PSR_AI.REASONING_EFFORT_OPTIONS.medium'),
  high: t('PSR_AI.REASONING_EFFORT_OPTIONS.high'),
  xhigh: t('PSR_AI.REASONING_EFFORT_OPTIONS.xhigh'),
  max: t('PSR_AI.REASONING_EFFORT_OPTIONS.max'),
}));

const featureCopy = computed(() => ({
  composer: {
    title: t('PSR_AI.FEATURES.composer.TITLE'),
    description: t('PSR_AI.FEATURES.composer.DESCRIPTION'),
  },
  travel_dates: {
    title: t('PSR_AI.FEATURES.travel_dates.TITLE'),
    description: t('PSR_AI.FEATURES.travel_dates.DESCRIPTION'),
  },
  copilot: {
    title: t('PSR_AI.FEATURES.copilot.TITLE'),
    description: t('PSR_AI.FEATURES.copilot.DESCRIPTION'),
  },
  recap: {
    title: t('PSR_AI.FEATURES.recap.TITLE'),
    description: t('PSR_AI.FEATURES.recap.DESCRIPTION'),
  },
}));

const knownDefaultUrls = computed(
  () => new Set(Object.values(defaultBaseUrls.value).filter(Boolean))
);

const applyLoadedSettings = data => {
  if (Array.isArray(data.provider_types) && data.provider_types.length) {
    providerTypes.value = data.provider_types;
  }
  if (Array.isArray(data.reasoning_efforts) && data.reasoning_efforts.length) {
    reasoningEfforts.value = data.reasoning_efforts;
  }
  if (data.default_base_urls && typeof data.default_base_urls === 'object') {
    defaultBaseUrls.value = {
      ...FALLBACK_BASE_URLS,
      ...data.default_base_urls,
    };
  }

  providers.value = (data.providers || []).map(item => ({
    id: item.id,
    name: item.name || '',
    provider_type: item.provider_type || 'openai_compatible',
    base_url: item.base_url || '',
    default_model: item.default_model || '',
    reasoning_effort: item.reasoning_effort || '',
    api_key: '',
    has_api_key: Boolean(item.has_api_key),
    enabled: item.enabled !== false,
  }));
  unreadableProviderIds.value = Array.isArray(data.unreadable_provider_ids)
    ? data.unreadable_provider_ids
    : [];

  FEATURE_KEYS.forEach(feature => {
    const route = data.routing?.[feature] || {};
    routing[feature] = {
      provider_id: route.provider_id || '',
      model: route.model || '',
      reasoning_effort: route.reasoning_effort || '',
      fallback_provider_id: route.fallback_provider_id || '',
      fallback_model: route.fallback_model || '',
      fallback_reasoning_effort: route.fallback_reasoning_effort || '',
    };
  });

  automation.auto_travel_dates_enabled = Boolean(
    data.automation?.auto_travel_dates_enabled
  );
  automation.auto_recap_enabled = Boolean(data.automation?.auto_recap_enabled);
  const rawDailyLimit = Number(data.automation?.recap_daily_account_limit);
  automation.recap_daily_account_limit =
    Number.isInteger(rawDailyLimit) &&
    rawDailyLimit >= MIN_RECAP_DAILY_ACCOUNT_LIMIT &&
    rawDailyLimit <= MAX_RECAP_DAILY_ACCOUNT_LIMIT
      ? rawDailyLimit
      : DEFAULT_RECAP_DAILY_ACCOUNT_LIMIT;
};

const loadSettings = async () => {
  initialLoading.value = true;
  statusMessage.value = '';
  statusError.value = false;
  const originalAccount = currentContext.value;
  try {
    const { data } = await window.axios.get(api.url);
    if (originalAccount === currentContext.value) {
      applyLoadedSettings(data);
    }
  } catch {
    statusMessage.value = t('PSR_AI.LOAD_ERROR');
    statusError.value = true;
  } finally {
    initialLoading.value = false;
  }
};

const addProvider = () => {
  providers.value.push({
    id: generateUuid(),
    name: '',
    provider_type: 'openai_compatible',
    base_url: '',
    default_model: '',
    reasoning_effort: '',
    api_key: '',
    has_api_key: false,
    enabled: true,
  });
};

const onProviderTypeChange = provider => {
  const currentUrl = provider.base_url.trim();
  const suggestedUrl = defaultBaseUrls.value[provider.provider_type] || '';
  if (!currentUrl || knownDefaultUrls.value.has(currentUrl)) {
    provider.base_url = suggestedUrl;
  }
};

const removeProvider = index => {
  const [removed] = providers.value.splice(index, 1);
  if (!removed) return;

  delete testResultsById[removed.id];
  delete testingById[removed.id];

  FEATURE_KEYS.forEach(feature => {
    if (routing[feature].provider_id === removed.id) {
      routing[feature].provider_id = '';
      routing[feature].model = '';
      routing[feature].reasoning_effort = '';
      routing[feature].fallback_provider_id = '';
      routing[feature].fallback_model = '';
      routing[feature].fallback_reasoning_effort = '';
    } else if (routing[feature].fallback_provider_id === removed.id) {
      routing[feature].fallback_provider_id = '';
      routing[feature].fallback_model = '';
      routing[feature].fallback_reasoning_effort = '';
    }
  });
};

const onPrimaryProviderChange = feature => {
  const route = routing[feature];
  if (!route.provider_id) {
    route.model = '';
    route.reasoning_effort = '';
    route.fallback_provider_id = '';
    route.fallback_model = '';
    route.fallback_reasoning_effort = '';
  }
};

const onFallbackProviderChange = feature => {
  if (!routing[feature].fallback_provider_id) {
    routing[feature].fallback_model = '';
    routing[feature].fallback_reasoning_effort = '';
  }
};

const fallbackOptionsFor = () => providers.value;

const isSameProviderFallback = feature =>
  Boolean(
    routing[feature].provider_id &&
      routing[feature].fallback_provider_id === routing[feature].provider_id
  );

const isSameEffectiveModel = feature => {
  if (!isSameProviderFallback(feature)) return false;
  const provider = providers.value.find(
    item => item.id === routing[feature].provider_id
  );
  const defaultModel = provider?.default_model?.trim() || '';
  const primaryModel = routing[feature].model.trim() || defaultModel;
  const fallbackModel = routing[feature].fallback_model.trim() || defaultModel;
  return primaryModel === fallbackModel;
};

const isProviderInactive = providerId => {
  if (!providerId) return false;
  const found = providers.value.find(provider => provider.id === providerId);
  return Boolean(found && !found.enabled);
};

const providerOptionLabel = provider => {
  const baseName = provider.name.trim() || t('PSR_AI.NEW_PROVIDER_LABEL');
  const modelPart = provider.default_model.trim()
    ? ` (${provider.default_model.trim()})`
    : '';
  const suffix = provider.enabled ? '' : ` · ${t('PSR_AI.DISABLED_BADGE')}`;
  return `${baseName}${modelPart}${suffix}`;
};

const canTestProvider = provider =>
  Boolean(
    provider.base_url.trim() &&
      provider.default_model.trim() &&
      (provider.api_key.trim() || provider.has_api_key)
  );

const testProvider = async provider => {
  if (testingById[provider.id] || !canTestProvider(provider)) return;

  testingById[provider.id] = true;
  delete testResultsById[provider.id];

  try {
    const { data } = await window.axios.post(`${api.url}/test_connection`, {
      id: provider.id,
      name: provider.name.trim(),
      provider_type: provider.provider_type,
      base_url: provider.base_url.trim(),
      default_model: provider.default_model.trim(),
      reasoning_effort: provider.reasoning_effort,
      api_key: provider.api_key.trim(),
    });
    testResultsById[provider.id] = {
      ok: true,
      message: t('PSR_AI.TEST_SUCCESS', {
        latency: data.latency_ms ?? 0,
        model: data.model || provider.default_model.trim(),
      }),
    };
  } catch (error) {
    const serverError = error?.response?.data?.error;
    testResultsById[provider.id] = {
      ok: false,
      message: serverError
        ? t('PSR_AI.TEST_ERROR', { error: serverError })
        : t('PSR_AI.TEST_GENERIC_ERROR'),
    };
  } finally {
    testingById[provider.id] = false;
  }
};

const saveSettings = async () => {
  if (busy.value) return;
  busy.value = true;
  statusMessage.value = '';
  statusError.value = false;
  const originalAccount = currentContext.value;

  const payload = {
    providers: providers.value.map(provider => ({
      id: provider.id,
      name: provider.name.trim(),
      provider_type: provider.provider_type,
      base_url: provider.base_url.trim(),
      default_model: provider.default_model.trim(),
      reasoning_effort: provider.reasoning_effort,
      api_key: provider.api_key.trim(),
      enabled: provider.enabled,
    })),
    routing: Object.fromEntries(
      FEATURE_KEYS.map(feature => [
        feature,
        {
          provider_id: routing[feature].provider_id,
          model: routing[feature].model.trim(),
          reasoning_effort: routing[feature].reasoning_effort,
          fallback_provider_id: routing[feature].fallback_provider_id,
          fallback_model: routing[feature].fallback_model.trim(),
          fallback_reasoning_effort: routing[feature].fallback_reasoning_effort,
        },
      ])
    ),
    automation: {
      auto_travel_dates_enabled: Boolean(automation.auto_travel_dates_enabled),
      auto_recap_enabled: Boolean(automation.auto_recap_enabled),
      recap_daily_account_limit: Number(automation.recap_daily_account_limit),
    },
  };

  try {
    const { data } = await window.axios.patch(api.url, payload);
    if (originalAccount === currentContext.value) {
      applyLoadedSettings(data);
      store?.dispatch?.('accounts/get', {
        accountId: accountId.value,
        silent: true,
      });
    }
    statusMessage.value = t('PSR_AI.SAVED');
  } catch (error) {
    statusMessage.value =
      error?.response?.data?.error || t('PSR_AI.SAVE_ERROR');
    statusError.value = true;
  } finally {
    busy.value = false;
  }
};

onMounted(loadSettings);
</script>

<template>
  <SettingsLayout :is-loading="initialLoading">
    <template #header>
      <BaseSettingsHeader
        :title="t('PSR_AI.TITLE')"
        :description="t('PSR_AI.SETTINGS_DESCRIPTION')"
        :back-button-label="t('INTEGRATION_SETTINGS.HEADER')"
        icon-name="sparkles"
      />
    </template>

    <template #body>
      <form
        class="flex max-w-4xl flex-col gap-6 pb-8"
        @submit.prevent="saveSettings"
      >
        <div
          v-if="unreadableProviderIds.length"
          role="alert"
          data-testid="unreadable-providers-alert"
          class="flex flex-col gap-1 rounded-xl border border-n-amber-6 bg-n-amber-2 p-4 text-sm text-n-amber-11"
        >
          <strong class="font-semibold">
            {{
              t('PSR_AI.UNREADABLE_PROVIDERS_TITLE', {
                count: unreadableProviderIds.length,
              })
            }}
          </strong>
          <p class="m-0 text-xs">
            {{ t('PSR_AI.UNREADABLE_PROVIDERS_DESCRIPTION') }}
          </p>
        </div>

        <section
          class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-solid-2 p-6"
        >
          <header
            class="flex flex-col justify-between gap-3 sm:flex-row sm:items-center"
          >
            <div class="flex flex-col gap-1">
              <h2 class="m-0 text-base font-semibold text-n-slate-12">
                {{ t('PSR_AI.PROVIDERS_TITLE') }}
              </h2>
              <p class="m-0 text-sm text-n-slate-11">
                {{ t('PSR_AI.PROVIDERS_SUBTITLE') }}
              </p>
            </div>
            <NextButton
              type="button"
              faded
              blue
              sm
              icon="i-lucide-plus"
              data-testid="add-provider-button"
              :label="t('PSR_AI.ADD_PROVIDER')"
              @click="addProvider"
            />
          </header>

          <p
            v-if="!providers.length"
            class="m-0 rounded-lg border border-dashed border-n-weak px-4 py-6 text-center text-sm text-n-slate-11"
          >
            {{ t('PSR_AI.EMPTY_PROVIDERS') }}
          </p>

          <div
            v-for="(provider, index) in providers"
            :key="provider.id"
            data-testid="provider-card"
            class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-background p-4"
          >
            <div class="flex flex-wrap items-center justify-between gap-3">
              <div class="flex items-center gap-2">
                <h3 class="m-0 text-sm font-semibold text-n-slate-12">
                  {{ provider.name.trim() || t('PSR_AI.NEW_PROVIDER_LABEL') }}
                </h3>
                <span
                  v-if="provider.has_api_key"
                  class="rounded-full bg-n-teal-3 px-2 py-0.5 text-xs font-medium text-n-teal-11"
                >
                  {{ t('PSR_AI.API_KEY_SAVED') }}
                </span>
                <span
                  v-if="!provider.enabled"
                  class="rounded-full bg-n-slate-3 px-2 py-0.5 text-xs font-medium text-n-slate-11"
                >
                  {{ t('PSR_AI.DISABLED_BADGE') }}
                </span>
              </div>

              <div class="flex items-center gap-3">
                <label
                  class="flex cursor-pointer items-center gap-1.5 text-xs font-medium text-n-slate-12"
                >
                  <input v-model="provider.enabled" type="checkbox" />
                  <span>{{ t('PSR_AI.ENABLED') }}</span>
                </label>

                <NextButton
                  type="button"
                  faded
                  slate
                  xs
                  icon="i-lucide-plug-zap"
                  data-testid="test-provider-button"
                  :label="
                    testingById[provider.id]
                      ? t('PSR_AI.TESTING')
                      : t('PSR_AI.TEST_CONNECTION')
                  "
                  :is-loading="Boolean(testingById[provider.id])"
                  :disabled="!canTestProvider(provider)"
                  @click="testProvider(provider)"
                />

                <NextButton
                  type="button"
                  faded
                  ruby
                  xs
                  icon="i-lucide-trash-2"
                  data-testid="remove-provider-button"
                  :aria-label="t('PSR_AI.REMOVE_PROVIDER')"
                  @click="removeProvider(index)"
                />
              </div>
            </div>

            <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.NAME') }}
                </span>
                <input
                  v-model="provider.name"
                  required
                  data-testid="provider-name-input"
                  :placeholder="t('PSR_AI.NAME_PLACEHOLDER')"
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
              </label>

              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.PROVIDER_TYPE') }}
                </span>
                <select
                  v-model="provider.provider_type"
                  data-testid="provider-type-select"
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                  @change="onProviderTypeChange(provider)"
                >
                  <option
                    v-for="type in providerTypes"
                    :key="type"
                    :value="type"
                  >
                    {{ providerTypeLabels[type] || type }}
                  </option>
                </select>
              </label>

              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.BASE_URL') }}
                </span>
                <input
                  v-model="provider.base_url"
                  type="url"
                  required
                  data-testid="provider-url-input"
                  :placeholder="
                    defaultBaseUrls[provider.provider_type] ||
                    t('PSR_AI.BASE_URL_PLACEHOLDER')
                  "
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
              </label>

              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.DEFAULT_MODEL') }}
                </span>
                <input
                  v-model="provider.default_model"
                  required
                  data-testid="provider-model-input"
                  :placeholder="t('PSR_AI.DEFAULT_MODEL_PLACEHOLDER')"
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
              </label>
            </div>

            <div class="grid grid-cols-1 gap-4 md:grid-cols-2">
              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.API_KEY') }}
                </span>
                <input
                  v-model="provider.api_key"
                  type="password"
                  autocomplete="new-password"
                  data-testid="provider-key-input"
                  :required="!provider.has_api_key"
                  :placeholder="
                    provider.has_api_key ? MASKED_KEY_PLACEHOLDER : ''
                  "
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
                <span class="text-xs text-n-slate-11">
                  {{ t('PSR_AI.API_KEY_HINT') }}
                </span>
              </label>

              <label class="flex flex-col gap-1.5">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.REASONING_EFFORT') }}
                </span>
                <select
                  v-model="provider.reasoning_effort"
                  data-testid="provider-reasoning-effort-select"
                  class="h-10 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                >
                  <option value="">
                    {{ t('PSR_AI.REASONING_EFFORT_DEFAULT_OPTION') }}
                  </option>
                  <option
                    v-for="effort in reasoningEfforts"
                    :key="effort"
                    :value="effort"
                  >
                    {{ reasoningEffortLabels[effort] || effort }}
                  </option>
                </select>
                <span class="text-xs text-n-slate-11">
                  {{ t('PSR_AI.REASONING_EFFORT_HINT') }}
                </span>
              </label>
            </div>

            <p
              v-if="testResultsById[provider.id]"
              role="status"
              data-testid="provider-test-status"
              class="m-0 rounded-lg px-3 py-2 text-xs font-medium"
              :class="
                testResultsById[provider.id].ok
                  ? 'bg-n-teal-3 text-n-teal-11'
                  : 'bg-n-ruby-3 text-n-ruby-11'
              "
            >
              {{ testResultsById[provider.id].message }}
            </p>
          </div>
        </section>

        <section
          class="flex flex-col gap-4 rounded-xl border border-n-weak bg-n-solid-2 p-6"
        >
          <header class="flex flex-col gap-1">
            <h2 class="m-0 text-base font-semibold text-n-slate-12">
              {{ t('PSR_AI.ROUTING_TITLE') }}
            </h2>
            <p class="m-0 text-sm text-n-slate-11">
              {{ t('PSR_AI.ROUTING_SUBTITLE') }}
            </p>
          </header>

          <div
            v-for="feature in FEATURE_KEYS"
            :key="feature"
            :data-testid="`routing-${feature}`"
            class="flex flex-col gap-3 rounded-xl border border-n-weak bg-n-background p-4"
          >
            <div class="flex flex-col gap-0.5">
              <h3 class="m-0 text-sm font-semibold text-n-slate-12">
                {{ featureCopy[feature].title }}
              </h3>
              <p class="m-0 text-xs text-n-slate-11">
                {{ featureCopy[feature].description }}
              </p>
            </div>

            <div class="grid grid-cols-1 gap-3 md:grid-cols-3">
              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.PRIMARY_PROVIDER') }}
                </span>
                <select
                  v-model="routing[feature].provider_id"
                  :data-testid="`routing-${feature}-primary`"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                  @change="onPrimaryProviderChange(feature)"
                >
                  <option value="">
                    {{ t('PSR_AI.NONE_OPTION') }}
                  </option>
                  <option
                    v-for="provider in providers"
                    :key="provider.id"
                    :value="provider.id"
                  >
                    {{ providerOptionLabel(provider) }}
                  </option>
                </select>
                <span
                  v-if="isProviderInactive(routing[feature].provider_id)"
                  class="text-xs text-n-amber-11"
                >
                  {{ t('PSR_AI.INACTIVE_PROVIDER_WARNING') }}
                </span>
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.MODEL_OVERRIDE') }}
                </span>
                <input
                  v-model="routing[feature].model"
                  :disabled="!routing[feature].provider_id"
                  :data-testid="`routing-${feature}-model`"
                  :placeholder="t('PSR_AI.MODEL_OVERRIDE_PLACEHOLDER')"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none disabled:opacity-50"
                />
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.REASONING_EFFORT_OVERRIDE') }}
                </span>
                <select
                  v-model="routing[feature].reasoning_effort"
                  :disabled="!routing[feature].provider_id"
                  :data-testid="`routing-${feature}-reasoning-effort`"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none disabled:opacity-50"
                >
                  <option value="">
                    {{ t('PSR_AI.REASONING_EFFORT_INHERIT_OPTION') }}
                  </option>
                  <option
                    v-for="effort in reasoningEfforts"
                    :key="effort"
                    :value="effort"
                  >
                    {{ reasoningEffortLabels[effort] || effort }}
                  </option>
                </select>
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.FALLBACK_PROVIDER') }}
                </span>
                <select
                  v-model="routing[feature].fallback_provider_id"
                  :disabled="!routing[feature].provider_id"
                  :data-testid="`routing-${feature}-fallback`"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none disabled:opacity-50"
                  @change="onFallbackProviderChange(feature)"
                >
                  <option value="">
                    {{ t('PSR_AI.NO_FALLBACK_OPTION') }}
                  </option>
                  <option
                    v-for="provider in fallbackOptionsFor()"
                    :key="provider.id"
                    :value="provider.id"
                  >
                    {{ providerOptionLabel(provider) }}
                  </option>
                </select>
                <span
                  v-if="
                    isProviderInactive(routing[feature].fallback_provider_id)
                  "
                  :data-testid="`routing-${feature}-fallback-inactive-warning`"
                  class="text-xs text-n-amber-11"
                >
                  {{ t('PSR_AI.INACTIVE_PROVIDER_WARNING') }}
                </span>
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.FALLBACK_MODEL_OVERRIDE') }}
                </span>
                <input
                  v-model="routing[feature].fallback_model"
                  :disabled="!routing[feature].fallback_provider_id"
                  :data-testid="`routing-${feature}-fallback-model`"
                  :placeholder="t('PSR_AI.MODEL_OVERRIDE_PLACEHOLDER')"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none disabled:opacity-50"
                />
                <span
                  v-if="isSameProviderFallback(feature)"
                  :data-testid="`routing-${feature}-same-provider-hint`"
                  class="text-xs"
                  :class="
                    isSameEffectiveModel(feature)
                      ? 'text-n-amber-11'
                      : 'text-n-slate-11'
                  "
                >
                  {{ t('PSR_AI.SAME_PROVIDER_FALLBACK_HINT') }}
                </span>
              </label>

              <label class="flex flex-col gap-1">
                <span class="text-xs font-medium text-n-slate-11">
                  {{ t('PSR_AI.FALLBACK_REASONING_EFFORT_OVERRIDE') }}
                </span>
                <select
                  v-model="routing[feature].fallback_reasoning_effort"
                  :disabled="!routing[feature].fallback_provider_id"
                  :data-testid="`routing-${feature}-fallback-reasoning-effort`"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none disabled:opacity-50"
                >
                  <option value="">
                    {{ t('PSR_AI.REASONING_EFFORT_INHERIT_OPTION') }}
                  </option>
                  <option
                    v-for="effort in reasoningEfforts"
                    :key="effort"
                    :value="effort"
                  >
                    {{ reasoningEffortLabels[effort] || effort }}
                  </option>
                </select>
              </label>
            </div>

            <div
              v-if="feature === 'travel_dates'"
              data-testid="travel-dates-automation-section"
              class="flex flex-col gap-2 border-t border-n-weak pt-3"
            >
              <span
                class="text-[11px] font-semibold uppercase tracking-wide text-n-slate-10"
              >
                {{ t('PSR_AI.AUTOMATION.TITLE') }}
              </span>
              <div class="flex items-start justify-between gap-4">
                <div class="flex flex-col gap-0.5">
                  <span
                    id="auto-travel-dates-label"
                    class="text-xs font-semibold text-n-slate-12"
                  >
                    {{ t('PSR_AI.AUTOMATION.AUTO_TRAVEL_DATES_TITLE') }}
                  </span>
                  <p class="m-0 text-xs text-n-slate-11">
                    {{ t('PSR_AI.AUTOMATION.AUTO_TRAVEL_DATES_DESCRIPTION') }}
                  </p>
                </div>
                <Switch
                  v-model="automation.auto_travel_dates_enabled"
                  data-testid="auto-travel-dates-toggle"
                  aria-labelledby="auto-travel-dates-label"
                  class="mt-0.5 shrink-0"
                />
              </div>
            </div>

            <div
              v-else-if="feature === 'recap'"
              data-testid="recap-automation-section"
              class="flex flex-col gap-3 border-t border-n-weak pt-3"
            >
              <span
                class="text-[11px] font-semibold uppercase tracking-wide text-n-slate-10"
              >
                {{ t('PSR_AI.AUTOMATION.TITLE') }}
              </span>
              <div class="flex items-start justify-between gap-4">
                <div class="flex flex-col gap-0.5">
                  <span
                    id="auto-recap-label"
                    class="text-xs font-semibold text-n-slate-12"
                  >
                    {{ t('PSR_AI.AUTOMATION.AUTO_RECAP_TITLE') }}
                  </span>
                  <p class="m-0 text-xs text-n-slate-11">
                    {{ t('PSR_AI.AUTOMATION.AUTO_RECAP_DESCRIPTION') }}
                  </p>
                </div>
                <Switch
                  v-model="automation.auto_recap_enabled"
                  data-testid="auto-recap-toggle"
                  aria-labelledby="auto-recap-label"
                  class="mt-0.5 shrink-0"
                />
              </div>
              <label class="flex flex-col gap-1 sm:max-w-xs">
                <span class="text-xs font-medium text-n-slate-12">
                  {{ t('PSR_AI.AUTOMATION.RECAP_DAILY_LIMIT_TITLE') }}
                </span>
                <input
                  v-model.number="automation.recap_daily_account_limit"
                  type="number"
                  :min="MIN_RECAP_DAILY_ACCOUNT_LIMIT"
                  :max="MAX_RECAP_DAILY_ACCOUNT_LIMIT"
                  step="1"
                  required
                  data-testid="recap-daily-limit-input"
                  class="h-9 w-full rounded-lg border border-n-weak bg-n-alpha-black2 px-2.5 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
                />
                <span class="text-xs text-n-slate-11">
                  {{ t('PSR_AI.AUTOMATION.RECAP_DAILY_LIMIT_DESCRIPTION') }}
                </span>
              </label>
            </div>
          </div>
        </section>

        <div class="flex flex-wrap items-center justify-between gap-4">
          <p
            v-if="statusMessage"
            role="status"
            data-testid="psr-ai-status"
            class="m-0 text-sm font-medium"
            :class="statusError ? 'text-n-ruby-11' : 'text-n-teal-11'"
          >
            {{ statusMessage }}
          </p>
          <span v-else />
          <NextButton
            type="submit"
            blue
            data-testid="save-psr-ai-button"
            :is-loading="busy"
            :label="t('PSR_AI.SAVE')"
          />
        </div>
      </form>
    </template>
  </SettingsLayout>
</template>
