<script setup>
import { computed, onBeforeUnmount, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useMapGetter } from 'dashboard/composables/store';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import TourInterestsAPI from 'dashboard/api/conversations/tourInterests';
import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  conversationId: {
    type: [Number, String],
    required: true,
  },
  contact: {
    type: Object,
    default: () => ({}),
  },
});

const { t } = useI18n();

const getRecap = useMapGetter('psrRecap/getRecap');
const getIsRecapFetching = useMapGetter('psrRecap/isFetching');
const getConversationLabels = useMapGetter(
  'conversationLabels/getConversationLabels'
);
const getHasConversationLabels = useMapGetter(
  'conversationLabels/hasConversationLabels'
);
const getConversationLabelsUIFlags = useMapGetter(
  'conversationLabels/getUIFlags'
);
const getContactLabels = useMapGetter('contactLabels/getContactLabels');
const getHasContactLabels = useMapGetter('contactLabels/hasContactLabels');
const getContactLabelsUIFlags = useMapGetter('contactLabels/getUIFlags');
const getContactsUIFlags = useMapGetter('contacts/getUIFlags');

const saving = ref(false);
const importing = ref(false);
const syncing = ref(false);
const tags = ref([]);
const catalog = ref([]);
const viariConfigured = ref(false);
const viariLinked = ref(false);
const selectedToAdd = ref('');
const {
  run: runFetch,
  abort: abortFetch,
  isPending: loading,
} = useAbortableRequest();

let conversationGeneration = 0;
let refreshScheduled = false;
let pendingRefresh = false;

const isGroupConversation = computed(() =>
  String(props.contact?.identifier || '').endsWith('@g.us')
);

const isMutating = computed(
  () => saving.value || importing.value || syncing.value
);

const labelsKey = labels => {
  if (!Array.isArray(labels)) return null;
  return labels.map(String).sort().join('|');
};

const recapRefreshKey = computed(() => {
  const recap = getRecap.value?.(props.conversationId);
  if (!recap || recap.status === 'updating') return null;

  return [
    recap.status,
    recap.generated_at,
    recap.last_message_id,
    recap.summary_text,
  ].join('|');
});

const conversationLabelsKey = computed(() => {
  if (
    getHasConversationLabels.value &&
    !getHasConversationLabels.value(props.conversationId)
  ) {
    return null;
  }
  return labelsKey(getConversationLabels.value?.(props.conversationId));
});

const contactLabelsKey = computed(() => {
  if (
    getHasContactLabels.value &&
    !getHasContactLabels.value(props.contact?.id)
  ) {
    return null;
  }
  return labelsKey(getContactLabels.value?.(props.contact?.id));
});

const contactInterestMetaKey = computed(() => {
  const meta = props.contact?.additional_attributes?.psr_tour_interests;
  if (!meta) return null;

  return [meta.updated_at || '', labelsKey(meta.tags)].join('|');
});

const catalogBySlug = computed(() =>
  catalog.value.reduce((acc, item) => {
    acc[item.slug] = item;
    return acc;
  }, {})
);

const availableOptions = computed(() => {
  const active = new Set(tags.value);
  return catalog.value.filter(item => !active.has(item.slug));
});

const displayNameFor = slug =>
  catalogBySlug.value[slug]?.name ||
  slug.replace(/^interesse-/, '').replace(/-/g, ' ');

const applyState = data => {
  if (!data) return;
  tags.value = Array.isArray(data.tags) ? data.tags : [];
  catalog.value = Array.isArray(data.catalog) ? data.catalog : [];
  viariConfigured.value = Boolean(data.viari_configured);
  viariLinked.value = Boolean(data.viari_linked);
};

const isCurrentConversation = (conversationId, generation) =>
  generation === conversationGeneration &&
  String(props.conversationId) === String(conversationId) &&
  !isGroupConversation.value;

const fetchInterests = async () => {
  const targetConversationId = props.conversationId;
  const generation = conversationGeneration;
  if (!targetConversationId || isGroupConversation.value) return;

  try {
    const data = await runFetch(async signal => {
      const { data: responseData } = await TourInterestsAPI.get(
        targetConversationId,
        { signal }
      );
      return responseData;
    });
    if (!data || !isCurrentConversation(targetConversationId, generation))
      return;
    if (isMutating.value) {
      pendingRefresh = true;
      return;
    }
    applyState(data);
  } catch {
    // Keep silent if unavailable
  }
};

const scheduleInterestsRefresh = () => {
  if (isMutating.value || getConversationLabelsUIFlags.value?.isUpdating) {
    pendingRefresh = true;
    return;
  }
  if (refreshScheduled) return;
  refreshScheduled = true;
  const generation = conversationGeneration;

  Promise.resolve().then(() => {
    refreshScheduled = false;
    if (generation !== conversationGeneration) return;
    if (isGroupConversation.value) return;
    if (isMutating.value || getConversationLabelsUIFlags.value?.isUpdating) {
      pendingRefresh = true;
      return;
    }

    pendingRefresh = false;
    fetchInterests();
  });
};

const persistTags = async nextTags => {
  const targetConversationId = props.conversationId;
  const generation = conversationGeneration;
  abortFetch();
  saving.value = true;
  try {
    const { data } = await TourInterestsAPI.update(
      targetConversationId,
      nextTags
    );
    if (isCurrentConversation(targetConversationId, generation)) {
      applyState(data);
    }
  } catch {
    if (isCurrentConversation(targetConversationId, generation)) {
      useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.UPDATE_ERROR'));
    }
  } finally {
    if (generation === conversationGeneration) {
      saving.value = false;
    }
  }
};

const onAddSelected = async () => {
  const slug = selectedToAdd.value;
  if (!slug || tags.value.includes(slug)) return;

  selectedToAdd.value = '';
  await persistTags([...tags.value, slug]);
};

const onRemoveTag = async slug => {
  await persistTags(tags.value.filter(item => item !== slug));
};

const onImportViari = async () => {
  const targetConversationId = props.conversationId;
  const generation = conversationGeneration;
  abortFetch();
  importing.value = true;
  try {
    const { data } = await TourInterestsAPI.importViari(targetConversationId);
    if (!isCurrentConversation(targetConversationId, generation)) return;
    applyState(data);
    useAlert(
      t('CONTACT_PANEL.TOUR_INTERESTS.IMPORT_SUCCESS', {
        count: data.imported_count ?? 0,
      })
    );
  } catch {
    if (isCurrentConversation(targetConversationId, generation)) {
      useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.IMPORT_ERROR'));
    }
  } finally {
    if (generation === conversationGeneration) {
      importing.value = false;
    }
  }
};

const onSyncViari = async () => {
  if (!tags.value.length) return;

  const targetConversationId = props.conversationId;
  const generation = conversationGeneration;
  const tagsToSync = tags.value;
  abortFetch();
  syncing.value = true;
  try {
    const { data } = await TourInterestsAPI.syncViari(
      targetConversationId,
      tagsToSync
    );
    if (!isCurrentConversation(targetConversationId, generation)) return;
    if (data.state) applyState(data.state);
    useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.SYNC_SUCCESS'));
  } catch {
    if (isCurrentConversation(targetConversationId, generation)) {
      useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.SYNC_ERROR'));
    }
  } finally {
    if (generation === conversationGeneration) {
      syncing.value = false;
    }
  }
};

watch(
  () => props.conversationId,
  () => {
    conversationGeneration += 1;
    abortFetch();
    refreshScheduled = false;
    pendingRefresh = false;
    saving.value = false;
    importing.value = false;
    syncing.value = false;
    selectedToAdd.value = '';
    fetchInterests();
  },
  { immediate: true }
);

watch(
  [() => props.conversationId, recapRefreshKey],
  ([conversationId, nextKey], [previousConversationId, previousKey]) => {
    if (String(conversationId) !== String(previousConversationId)) return;
    if (!nextKey || nextKey === previousKey) return;
    if (previousKey === null && getIsRecapFetching.value?.(conversationId))
      return;
    scheduleInterestsRefresh();
  },
  { flush: 'sync' }
);

watch(
  [() => props.conversationId, conversationLabelsKey],
  ([conversationId, nextKey], [previousConversationId, previousKey]) => {
    if (String(conversationId) !== String(previousConversationId)) return;
    if (nextKey === null || nextKey === previousKey) return;
    if (previousKey === null && getConversationLabelsUIFlags.value?.isFetching)
      return;
    scheduleInterestsRefresh();
  },
  { flush: 'sync' }
);

watch(
  [() => props.conversationId, () => props.contact?.id, contactLabelsKey],
  (
    [conversationId, contactId, nextKey],
    [previousConversationId, previousContactId, previousKey]
  ) => {
    if (String(conversationId) !== String(previousConversationId)) return;
    if (String(contactId) !== String(previousContactId)) return;
    if (nextKey === null || nextKey === previousKey) return;
    if (previousKey === null && getContactLabelsUIFlags.value?.isFetching)
      return;
    scheduleInterestsRefresh();
  },
  { flush: 'sync' }
);

watch(
  [() => props.conversationId, () => props.contact?.id, contactInterestMetaKey],
  (
    [conversationId, contactId, nextKey],
    [previousConversationId, previousContactId, previousKey]
  ) => {
    if (String(conversationId) !== String(previousConversationId)) return;
    if (String(contactId) !== String(previousContactId)) return;
    if (nextKey === previousKey) return;
    const contactUiFlags = getContactsUIFlags.value;
    if (
      previousKey === null &&
      (contactUiFlags?.isFetching || contactUiFlags?.isFetchingItem)
    )
      return;
    scheduleInterestsRefresh();
  },
  { flush: 'sync' }
);

watch(isMutating, (mutating, wasMutating) => {
  if (wasMutating && !mutating && pendingRefresh) {
    pendingRefresh = false;
    scheduleInterestsRefresh();
  }
});

watch(
  () => getConversationLabelsUIFlags.value?.isUpdating,
  (isUpdating, wasUpdating) => {
    if (wasUpdating && !isUpdating && pendingRefresh) {
      pendingRefresh = false;
      scheduleInterestsRefresh();
    }
  }
);

onBeforeUnmount(() => {
  conversationGeneration += 1;
  refreshScheduled = false;
  pendingRefresh = false;
  abortFetch();
});
</script>

<template>
  <section
    v-if="!isGroupConversation"
    data-testid="contact-tour-interests"
    class="mx-2 mb-3 rounded-lg border border-n-weak bg-n-solid-2 p-2.5 flex flex-col gap-2"
  >
    <div class="flex items-center justify-between gap-2">
      <span
        class="text-xs font-semibold text-n-slate-12 flex items-center gap-1.5"
      >
        <span class="i-lucide-compass size-3.5 text-n-blue-11" />
        {{ t('CONTACT_PANEL.TOUR_INTERESTS.TITLE') }}
      </span>
      <div class="flex items-center gap-1">
        <Button
          v-if="viariConfigured"
          xs
          ghost
          slate
          icon="i-lucide-download"
          :is-loading="importing"
          :title="t('CONTACT_PANEL.TOUR_INTERESTS.IMPORT_VIARI')"
          data-testid="tour-interests-import-viari"
          @click="onImportViari"
        />
        <Button
          v-if="viariConfigured && viariLinked && tags.length"
          xs
          ghost
          blue
          icon="i-lucide-upload"
          :is-loading="syncing"
          :title="t('CONTACT_PANEL.TOUR_INTERESTS.SYNC_VIARI')"
          data-testid="tour-interests-sync-viari"
          @click="onSyncViari"
        />
      </div>
    </div>

    <div v-if="tags.length" class="flex flex-wrap gap-1">
      <span
        v-for="slug in tags"
        :key="slug"
        data-testid="tour-interest-chip"
        class="inline-flex items-center gap-1 rounded-md bg-n-blue-3 px-2 py-0.5 text-xs font-medium text-n-blue-11"
      >
        <span>{{ displayNameFor(slug) }}</span>
        <button
          type="button"
          class="hover:text-n-ruby-11 leading-none"
          :disabled="saving"
          :aria-label="t('CONTACT_PANEL.TOUR_INTERESTS.REMOVE')"
          @click="onRemoveTag(slug)"
        >
          <span class="i-lucide-x size-3" />
        </button>
      </span>
    </div>
    <p v-else-if="!loading" class="text-xs text-n-slate-10 m-0">
      {{ t('CONTACT_PANEL.TOUR_INTERESTS.EMPTY') }}
    </p>

    <div v-if="availableOptions.length" class="flex items-center gap-1.5">
      <select
        v-model="selectedToAdd"
        data-testid="tour-interests-select"
        class="flex-1 min-w-0 rounded-md border border-n-weak bg-n-solid-1 px-2 py-1 text-xs text-n-slate-12"
        :disabled="saving"
        @change="onAddSelected"
      >
        <option value="">
          {{ t('CONTACT_PANEL.TOUR_INTERESTS.ADD_PLACEHOLDER') }}
        </option>
        <option
          v-for="option in availableOptions"
          :key="option.slug"
          :value="option.slug"
        >
          {{ option.name }}
        </option>
      </select>
    </div>
  </section>
</template>
