<script setup>
import { computed, onMounted, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useStore, useStoreGetters } from 'dashboard/composables/store';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import { getErrorMessage } from './helpers';

import SettingsLayout from '../SettingsLayout.vue';
import BaseSettingsHeader from '../components/BaseSettingsHeader.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';
import FunnelStagesSection from './FunnelStagesSection.vue';
import LabelMappingsSection from './LabelMappingsSection.vue';

defineOptions({
  name: 'FunnelTrackingSettings',
});

const { t } = useI18n();
const store = useStore();
const getters = useStoreGetters();

const activeTab = ref('stages');
const stages = ref([]);
const mappings = ref([]);
const isLoading = ref(true);
const fetchError = ref(false);

const labels = computed(() => getters['labels/getLabels'].value || []);

const tabs = computed(() => [
  { key: 'stages', label: t('FUNNEL_TRACKING.TABS.STAGES') },
  { key: 'mappings', label: t('FUNNEL_TRACKING.TABS.MAPPINGS') },
]);

const activeTabIndex = computed(() => {
  const index = tabs.value.findIndex(tab => tab.key === activeTab.value);
  return index >= 0 ? index : 0;
});

const fetchStages = async () => {
  const { data } = await psrFunnelTrackingAPI.getStages();
  stages.value = data?.payload || [];
};

const fetchMappings = async () => {
  const { data } = await psrFunnelTrackingAPI.getMappings();
  mappings.value = data?.payload || [];
};

const fetchAll = async () => {
  isLoading.value = true;
  fetchError.value = false;

  try {
    await Promise.all([
      store.dispatch('labels/get'),
      fetchStages(),
      fetchMappings(),
    ]);
  } catch (error) {
    fetchError.value = true;
    useAlert(getErrorMessage(error, t('FUNNEL_TRACKING.ERROR')));
  } finally {
    isLoading.value = false;
  }
};

const refreshStages = async () => {
  try {
    await fetchStages();
  } catch (error) {
    useAlert(getErrorMessage(error, t('FUNNEL_TRACKING.ERROR')));
  }
};

const refreshMappings = async () => {
  try {
    await fetchMappings();
  } catch (error) {
    useAlert(getErrorMessage(error, t('FUNNEL_TRACKING.ERROR')));
  }
};

const onTabChanged = tab => {
  if (!tab?.key || activeTab.value === tab.key) return;
  activeTab.value = tab.key;
};

onMounted(fetchAll);
</script>

<template>
  <SettingsLayout
    :is-loading="isLoading && !stages.length && !mappings.length && !fetchError"
    :loading-message="t('FUNNEL_TRACKING.LOADING')"
  >
    <template #header>
      <BaseSettingsHeader
        :title="t('FUNNEL_TRACKING.HEADER')"
        :description="t('FUNNEL_TRACKING.DESCRIPTION')"
      >
        <template #tabs>
          <TabBar
            :tabs="tabs"
            :initial-active-tab="activeTabIndex"
            @tab-changed="onTabChanged"
          />
        </template>
      </BaseSettingsHeader>
    </template>

    <template #body>
      <div class="flex flex-col w-full gap-4">
        <Banner
          v-if="fetchError"
          color="ruby"
          :action-label="t('FUNNEL_TRACKING.RETRY')"
          @action="fetchAll"
        >
          {{ t('FUNNEL_TRACKING.ERROR') }}
        </Banner>

        <FunnelStagesSection
          v-else-if="activeTab === 'stages'"
          :stages="stages"
          :labels="labels"
          :is-loading="isLoading"
          @refresh="refreshStages"
        />

        <LabelMappingsSection
          v-else
          :mappings="mappings"
          :labels="labels"
          :is-loading="isLoading"
          @refresh="refreshMappings"
        />
      </div>
    </template>
  </SettingsLayout>
</template>
