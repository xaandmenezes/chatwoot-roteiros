<script setup>
import { useStoreGetters, useStore } from 'dashboard/composables/store';
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { useBranding } from 'shared/composables/useBranding';
import { useAccount } from 'dashboard/composables/useAccount';
import {
  usePageCommands,
  recordCommands,
} from 'dashboard/modules/command-bar/composables/usePageCommands';
import { frontendURL } from 'dashboard/helper/URLHelper';
import { picoSearch } from '@chatwoot/pico-search';
import IntegrationItem from './IntegrationItem.vue';
import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';

const store = useStore();
const getters = useStoreGetters();
const { replaceInstallationName } = useBranding();
const { t } = useI18n();
const router = useRouter();
const { accountId } = useAccount();

const searchQuery = ref('');
const uiFlags = getters['integrations/getUIFlags'];

const integrationList = computed(
  () => getters['integrations/getAppIntegrations'].value
);

const PSR_AI_SEARCH_TERMS = [
  'ia',
  'ai',
  'llm',
  'psr',
  'openai',
  'gemini',
  'anthropic',
  'openrouter',
  'provedor',
  'provider',
];

const showViariCard = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  return !query || 'viari'.includes(query);
});

const showPsrAiCard = computed(() => {
  const query = searchQuery.value.trim().toLowerCase();
  if (!query) return true;
  return (
    t('PSR_AI.TITLE').toLowerCase().includes(query) ||
    PSR_AI_SEARCH_TERMS.some(
      term => term.includes(query) || query.includes(term)
    )
  );
});

const filteredIntegrationList = computed(() => {
  const query = searchQuery.value.trim();
  if (!query) return integrationList.value;
  return picoSearch(integrationList.value, query, ['name', 'description']);
});

onMounted(() => {
  store.dispatch('integrations/get');
});

usePageCommands(() =>
  recordCommands({
    id: 'configure_integration',
    title: t('INTEGRATION_APPS.CONFIGURE'),
    icon: 'i-lucide-settings-2',
    records: integrationList.value,
    label: integration => integration.name,
    run: integration =>
      router.push(
        frontendURL(
          `accounts/${accountId.value}/settings/integrations/${integration.id}`
        )
      ),
  })
);
</script>

<template>
  <SettingsLayout
    :is-loading="uiFlags.isFetching"
    :loading-message="$t('INTEGRATION_SETTINGS.LOADING')"
  >
    <template #header>
      <BaseSettingsHeader
        v-model:search-query="searchQuery"
        :title="$t('INTEGRATION_SETTINGS.HEADER')"
        :description="
          replaceInstallationName($t('INTEGRATION_SETTINGS.DESCRIPTION'))
        "
        :link-text="$t('INTEGRATION_SETTINGS.LEARN_MORE')"
        :search-placeholder="$t('INTEGRATION_SETTINGS.SEARCH_PLACEHOLDER')"
        feature-name="integrations"
      />
    </template>
    <template #body>
      <div class="flex-grow flex-shrink overflow-auto">
        <span
          v-if="
            !filteredIntegrationList.length &&
            searchQuery &&
            !showViariCard &&
            !showPsrAiCard
          "
          class="flex-1 flex items-center justify-center py-20 text-center text-body-main !text-base text-n-slate-11"
        >
          {{ $t('INTEGRATION_SETTINGS.NO_RESULTS') }}
        </span>
        <div
          v-else
          class="grid grid-cols-1 md:grid-cols-2 xl:grid-cols-3 gap-4"
        >
          <router-link
            v-if="showViariCard"
            :to="{ name: 'settings_integrations_viari', params: { accountId } }"
            class="rounded-lg border border-n-weak p-4"
          >
            {{ t('VIARI.TITLE') }}
          </router-link>
          <router-link
            v-if="showPsrAiCard"
            :to="{
              name: 'settings_integrations_psr_ai',
              params: { accountId },
            }"
            data-testid="psr-ai-integration-card"
            class="flex flex-col flex-1 gap-2 p-4 m-px outline outline-n-container outline-1 bg-n-card rounded-xl hover:outline-n-brand transition-colors"
          >
            <div class="flex items-center justify-between gap-2">
              <div class="flex items-center gap-2.5">
                <span
                  class="flex size-10 items-center justify-center rounded-md border border-n-weak bg-n-violet-3 text-n-violet-11"
                >
                  <span class="i-lucide-sparkles size-5" aria-hidden="true" />
                </span>
                <span class="text-heading-3 text-n-slate-12">
                  {{ t('PSR_AI.TITLE') }}
                </span>
              </div>
              <span class="text-xs font-medium text-n-brand">
                {{ t('PSR_AI.CONFIGURE') }}
              </span>
            </div>
            <p class="m-0 text-n-slate-11 text-body-main">
              {{ t('PSR_AI.CARD_DESCRIPTION') }}
            </p>
          </router-link>
          <IntegrationItem
            v-for="item in filteredIntegrationList"
            :id="item.id"
            :key="item.id"
            :logo="item.logo"
            :name="item.name"
            :description="item.description"
            :enabled="item.enabled"
          />
        </div>
      </div>
    </template>
  </SettingsLayout>
</template>
