<script setup>
import { computed, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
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

const loading = ref(false);
const saving = ref(false);
const importing = ref(false);
const syncing = ref(false);
const tags = ref([]);
const catalog = ref([]);
const viariConfigured = ref(false);
const viariLinked = ref(false);
const selectedToAdd = ref('');

const isGroupConversation = computed(() =>
  String(props.contact?.identifier || '').endsWith('@g.us')
);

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

const fetchInterests = async () => {
  if (!props.conversationId || isGroupConversation.value) return;

  loading.value = true;
  try {
    const { data } = await TourInterestsAPI.get(props.conversationId);
    applyState(data);
  } catch {
    // Keep silent if unavailable
  } finally {
    loading.value = false;
  }
};

const persistTags = async nextTags => {
  saving.value = true;
  try {
    const { data } = await TourInterestsAPI.update(
      props.conversationId,
      nextTags
    );
    applyState(data);
  } catch {
    useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.UPDATE_ERROR'));
  } finally {
    saving.value = false;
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
  importing.value = true;
  try {
    const { data } = await TourInterestsAPI.importViari(props.conversationId);
    applyState(data);
    useAlert(
      t('CONTACT_PANEL.TOUR_INTERESTS.IMPORT_SUCCESS', {
        count: data.imported_count ?? 0,
      })
    );
  } catch {
    useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.IMPORT_ERROR'));
  } finally {
    importing.value = false;
  }
};

const onSyncViari = async () => {
  if (!tags.value.length) return;

  syncing.value = true;
  try {
    const { data } = await TourInterestsAPI.syncViari(
      props.conversationId,
      tags.value
    );
    if (data.state) applyState(data.state);
    useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.SYNC_SUCCESS'));
  } catch {
    useAlert(t('CONTACT_PANEL.TOUR_INTERESTS.SYNC_ERROR'));
  } finally {
    syncing.value = false;
  }
};

watch(
  () => props.conversationId,
  () => {
    fetchInterests();
  },
  { immediate: true }
);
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
