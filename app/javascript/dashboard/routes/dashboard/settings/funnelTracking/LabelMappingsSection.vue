<script setup>
import { computed, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import psrFunnelTrackingAPI from 'dashboard/api/psrFunnelTracking';
import { MAPPING_TYPES, getErrorMessage } from './helpers';

import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import NextLabel from 'dashboard/components-next/label/Label.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';
import TabBar from 'dashboard/components-next/tabbar/TabBar.vue';

const props = defineProps({
  mappings: {
    type: Array,
    default: () => [],
  },
  labels: {
    type: Array,
    default: () => [],
  },
  isLoading: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['refresh']);

defineOptions({
  name: 'LabelMappingsSection',
});

const { t } = useI18n();

const activeMappingType = ref('origin');
const isFormOpen = ref(false);
const editingMappingId = ref(null);
const confirmDeleteId = ref(null);
const isSaving = ref(false);
const deletingId = ref(null);

const errors = reactive({
  labelTitle: '',
  canonicalValue: '',
});

const form = reactive({
  mappingType: 'origin',
  labelTitle: '',
  canonicalValue: '',
  originChannel: '',
  utmSource: '',
  utmMedium: '',
  priority: '',
  active: true,
});

const mappingTypeLabelMap = computed(() => ({
  origin: t('FUNNEL_TRACKING.MAPPINGS.TYPES.ORIGIN'),
  passeio: t('FUNNEL_TRACKING.MAPPINGS.TYPES.PASSEIO'),
  travel_month: t('FUNNEL_TRACKING.MAPPINGS.TYPES.TRAVEL_MONTH'),
}));

const filterTabs = computed(() =>
  MAPPING_TYPES.map(type => ({
    key: type,
    label: mappingTypeLabelMap.value[type],
    count: props.mappings.filter(item => item.mapping_type === type).length,
  }))
);

const activeTabIndex = computed(() => {
  const index = filterTabs.value.findIndex(
    tab => tab.key === activeMappingType.value
  );
  return index >= 0 ? index : 0;
});

const filteredMappings = computed(() =>
  props.mappings.filter(
    mapping => mapping.mapping_type === activeMappingType.value
  )
);

const labelOptions = computed(() =>
  props.labels.map(label => ({
    value: label.title,
    label: label.title,
  }))
);

const mappingTypeOptions = computed(() =>
  MAPPING_TYPES.map(type => ({
    value: type,
    label: mappingTypeLabelMap.value[type],
  }))
);

const isEditing = computed(() => editingMappingId.value !== null);
const isOriginMapping = computed(() => form.mappingType === 'origin');

const mappingTypeLabel = type =>
  mappingTypeLabelMap.value[type] || mappingTypeLabelMap.value.origin;

const resetErrors = () => {
  errors.labelTitle = '';
  errors.canonicalValue = '';
};

const resetForm = (mappingType = activeMappingType.value) => {
  form.mappingType = MAPPING_TYPES.includes(mappingType)
    ? mappingType
    : 'origin';
  form.labelTitle = '';
  form.canonicalValue = '';
  form.originChannel = '';
  form.utmSource = '';
  form.utmMedium = '';
  form.priority = '';
  form.active = true;
  resetErrors();
};

const openCreateForm = () => {
  editingMappingId.value = null;
  confirmDeleteId.value = null;
  resetForm(activeMappingType.value);
  isFormOpen.value = true;
};

const openEditForm = mapping => {
  editingMappingId.value = mapping.id;
  confirmDeleteId.value = null;
  form.mappingType = MAPPING_TYPES.includes(mapping.mapping_type)
    ? mapping.mapping_type
    : 'origin';
  form.labelTitle = mapping.label_title || '';
  form.canonicalValue = mapping.canonical_value || '';
  form.originChannel = mapping.origin_channel || '';
  form.utmSource = mapping.utm_source || '';
  form.utmMedium = mapping.utm_medium || '';
  form.priority =
    mapping.priority !== null && mapping.priority !== undefined
      ? String(mapping.priority)
      : '';
  form.active = mapping.active !== false;
  resetErrors();
  isFormOpen.value = true;
};

const closeForm = () => {
  if (isSaving.value) return;
  isFormOpen.value = false;
  editingMappingId.value = null;
  resetForm();
};

const onFilterTabChanged = tab => {
  if (!tab?.key) return;
  activeMappingType.value = tab.key;
  confirmDeleteId.value = null;
};

watch(
  () => form.labelTitle,
  value => {
    if (String(value || '').trim()) errors.labelTitle = '';
  }
);

watch(
  () => form.canonicalValue,
  value => {
    if (String(value || '').trim()) errors.canonicalValue = '';
  }
);

const optionalText = value => {
  const trimmed = String(value || '').trim();
  return trimmed || null;
};

const buildPayload = () => {
  const payload = {
    label_title: form.labelTitle.trim(),
    mapping_type: form.mappingType,
    canonical_value: form.canonicalValue.trim(),
    active: form.active,
  };

  if (form.mappingType === 'origin') {
    payload.origin_channel = optionalText(form.originChannel);
    payload.utm_source = optionalText(form.utmSource);
    payload.utm_medium = optionalText(form.utmMedium);
    if (
      form.priority !== '' &&
      form.priority !== null &&
      form.priority !== undefined
    ) {
      const parsedPriority = Number(form.priority);
      if (Number.isFinite(parsedPriority)) {
        payload.priority = parsedPriority;
      }
    }
  } else if (isEditing.value) {
    payload.origin_channel = null;
    payload.utm_source = null;
    payload.utm_medium = null;
  }

  return payload;
};

const submitForm = async () => {
  if (isSaving.value) return;

  errors.labelTitle = form.labelTitle.trim()
    ? ''
    : t('FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_REQUIRED');
  errors.canonicalValue = form.canonicalValue.trim()
    ? ''
    : t('FUNNEL_TRACKING.MAPPINGS.FORM.CANONICAL_REQUIRED');

  if (errors.labelTitle || errors.canonicalValue) return;

  isSaving.value = true;
  try {
    const payload = buildPayload();
    if (isEditing.value) {
      await psrFunnelTrackingAPI.updateMapping(editingMappingId.value, payload);
      useAlert(t('FUNNEL_TRACKING.MAPPINGS.ALERTS.UPDATED'));
    } else {
      await psrFunnelTrackingAPI.createMapping(payload);
      useAlert(t('FUNNEL_TRACKING.MAPPINGS.ALERTS.CREATED'));
    }
    activeMappingType.value = payload.mapping_type;
    isFormOpen.value = false;
    editingMappingId.value = null;
    resetForm(payload.mapping_type);
    emit('refresh');
  } catch (error) {
    useAlert(
      getErrorMessage(error, t('FUNNEL_TRACKING.MAPPINGS.ALERTS.SAVE_ERROR'))
    );
  } finally {
    isSaving.value = false;
  }
};

const requestDelete = mappingId => {
  confirmDeleteId.value = mappingId;
};

const cancelDelete = () => {
  confirmDeleteId.value = null;
};

const confirmDelete = async mappingId => {
  if (deletingId.value) return;
  deletingId.value = mappingId;
  try {
    await psrFunnelTrackingAPI.deleteMapping(mappingId);
    confirmDeleteId.value = null;
    useAlert(t('FUNNEL_TRACKING.MAPPINGS.ALERTS.DELETED'));
    emit('refresh');
  } catch (error) {
    useAlert(
      getErrorMessage(error, t('FUNNEL_TRACKING.MAPPINGS.ALERTS.DELETE_ERROR'))
    );
  } finally {
    deletingId.value = null;
  }
};

const hasPriority = mapping =>
  mapping.priority !== null &&
  mapping.priority !== undefined &&
  mapping.priority !== '';
</script>

<template>
  <section class="flex flex-col w-full gap-4">
    <div class="flex flex-wrap items-center justify-between gap-3">
      <div class="flex flex-col gap-1 min-w-0">
        <h2 class="m-0 text-heading-3 text-n-slate-12">
          {{ t('FUNNEL_TRACKING.MAPPINGS.TITLE') }}
        </h2>
        <p class="m-0 text-body-main text-n-slate-11">
          {{ t('FUNNEL_TRACKING.MAPPINGS.DESCRIPTION') }}
        </p>
      </div>
      <Button
        icon="i-lucide-plus"
        size="sm"
        data-test="add-mapping-btn"
        :label="t('FUNNEL_TRACKING.MAPPINGS.ADD_BTN')"
        :disabled="isLoading"
        @click="openCreateForm"
      />
    </div>

    <TabBar
      :tabs="filterTabs"
      :initial-active-tab="activeTabIndex"
      @tab-changed="onFilterTabChanged"
    />

    <form
      v-if="isFormOpen"
      data-test="mapping-form"
      class="flex flex-col gap-4 p-4 rounded-xl border border-n-weak bg-n-alpha-1"
      @submit.prevent="submitForm"
    >
      <div class="flex items-center justify-between gap-2">
        <h3 class="m-0 text-sm font-semibold text-n-slate-12">
          {{
            isEditing
              ? t('FUNNEL_TRACKING.MAPPINGS.FORM.EDIT_TITLE')
              : t('FUNNEL_TRACKING.MAPPINGS.FORM.CREATE_TITLE')
          }}
        </h3>
        <Button
          variant="ghost"
          color="slate"
          size="xs"
          icon="i-lucide-x"
          type="button"
          :aria-label="t('FUNNEL_TRACKING.MAPPINGS.FORM.CANCEL')"
          @click="closeForm"
        />
      </div>

      <div class="grid grid-cols-1 gap-4 sm:grid-cols-2">
        <div class="flex flex-col gap-1.5">
          <span class="text-sm font-medium text-n-slate-12">
            {{ t('FUNNEL_TRACKING.MAPPINGS.FORM.TYPE_LABEL') }}
          </span>
          <Select
            v-model="form.mappingType"
            data-test="mapping-type-select"
            :options="mappingTypeOptions"
            :aria-label="t('FUNNEL_TRACKING.MAPPINGS.FORM.TYPE_LABEL')"
          />
        </div>

        <div class="flex flex-col gap-1.5">
          <span class="text-sm font-medium text-n-slate-12">
            {{ t('FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_LABEL') }}
          </span>
          <ComboBox
            v-model="form.labelTitle"
            data-test="mapping-label-combobox"
            :options="labelOptions"
            :display-label="form.labelTitle"
            :placeholder="
              t('FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_PLACEHOLDER')
            "
            :search-placeholder="
              t('FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_SEARCH')
            "
            :empty-state="t('FUNNEL_TRACKING.MAPPINGS.FORM.LABEL_TITLE_EMPTY')"
            :has-error="Boolean(errors.labelTitle)"
            :message="errors.labelTitle"
          />
        </div>
      </div>

      <Input
        v-model="form.canonicalValue"
        data-test="mapping-canonical-input"
        :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.CANONICAL_LABEL')"
        :placeholder="t('FUNNEL_TRACKING.MAPPINGS.FORM.CANONICAL_PLACEHOLDER')"
        :message="errors.canonicalValue"
        :message-type="errors.canonicalValue ? 'error' : 'info'"
      />

      <div
        v-if="isOriginMapping"
        data-test="origin-extra-fields"
        class="grid grid-cols-1 gap-4 sm:grid-cols-2"
      >
        <Input
          v-model="form.originChannel"
          data-test="mapping-origin-channel-input"
          :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.ORIGIN_CHANNEL_LABEL')"
          :placeholder="
            t('FUNNEL_TRACKING.MAPPINGS.FORM.ORIGIN_CHANNEL_PLACEHOLDER')
          "
        />
        <Input
          v-model="form.priority"
          type="number"
          data-test="mapping-priority-input"
          :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.PRIORITY_LABEL')"
          :placeholder="t('FUNNEL_TRACKING.MAPPINGS.FORM.PRIORITY_PLACEHOLDER')"
        />
        <Input
          v-model="form.utmSource"
          data-test="mapping-utm-source-input"
          :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.UTM_SOURCE_LABEL')"
          :placeholder="
            t('FUNNEL_TRACKING.MAPPINGS.FORM.UTM_SOURCE_PLACEHOLDER')
          "
        />
        <Input
          v-model="form.utmMedium"
          data-test="mapping-utm-medium-input"
          :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.UTM_MEDIUM_LABEL')"
          :placeholder="
            t('FUNNEL_TRACKING.MAPPINGS.FORM.UTM_MEDIUM_PLACEHOLDER')
          "
        />
      </div>

      <div class="flex flex-wrap items-center justify-between gap-3 pt-1">
        <label class="flex items-center gap-2 cursor-pointer">
          <Switch v-model="form.active" data-test="mapping-active-switch" />
          <span class="text-sm text-n-slate-12">
            {{ t('FUNNEL_TRACKING.MAPPINGS.FORM.ACTIVE_LABEL') }}
          </span>
        </label>

        <div class="flex items-center gap-2">
          <Button
            variant="faded"
            color="slate"
            size="sm"
            type="button"
            :label="t('FUNNEL_TRACKING.MAPPINGS.FORM.CANCEL')"
            :disabled="isSaving"
            @click="closeForm"
          />
          <Button
            type="submit"
            size="sm"
            data-test="mapping-submit-btn"
            :is-loading="isSaving"
            :label="
              isEditing
                ? t('FUNNEL_TRACKING.MAPPINGS.FORM.SAVE')
                : t('FUNNEL_TRACKING.MAPPINGS.FORM.CREATE')
            "
          />
        </div>
      </div>
    </form>

    <div
      v-if="!filteredMappings.length"
      data-test="mappings-empty"
      class="flex items-center justify-center py-12 px-4 rounded-xl border border-dashed border-n-weak text-sm text-n-slate-11"
    >
      {{ t('FUNNEL_TRACKING.MAPPINGS.EMPTY') }}
    </div>

    <ul v-else class="flex flex-col p-0 m-0 list-none gap-3">
      <li
        v-for="mapping in filteredMappings"
        :key="mapping.id"
        :data-test="`mapping-card-${mapping.id}`"
        class="flex flex-col gap-3 p-4 rounded-xl border border-n-weak bg-n-solid-1"
      >
        <div class="flex flex-wrap items-start justify-between gap-3">
          <div class="flex flex-col gap-1.5 min-w-0">
            <div class="flex flex-wrap items-center gap-2">
              <NextLabel compact color="slate" :label="mapping.label_title" />
              <Icon
                icon="i-lucide-arrow-right"
                class="size-3.5 text-n-slate-10 shrink-0"
              />
              <span class="text-sm font-semibold text-n-slate-12">
                {{ mapping.canonical_value }}
              </span>
              <NextLabel
                compact
                color="blue"
                :label="mappingTypeLabel(mapping.mapping_type)"
              />
              <NextLabel
                compact
                :label="
                  mapping.active !== false
                    ? t('FUNNEL_TRACKING.STATUS.ACTIVE')
                    : t('FUNNEL_TRACKING.STATUS.INACTIVE')
                "
                :color="mapping.active !== false ? 'teal' : 'slate'"
              />
            </div>

            <div
              v-if="mapping.mapping_type === 'origin'"
              class="flex flex-wrap items-center gap-3 text-xs text-n-slate-11"
            >
              <span v-if="mapping.origin_channel">
                {{
                  t('FUNNEL_TRACKING.MAPPINGS.META.CHANNEL', {
                    value: mapping.origin_channel,
                  })
                }}
              </span>
              <span v-if="mapping.utm_source || mapping.utm_medium">
                {{
                  [mapping.utm_source, mapping.utm_medium]
                    .filter(Boolean)
                    .join(' / ')
                }}
              </span>
              <span v-if="hasPriority(mapping)">
                {{
                  t('FUNNEL_TRACKING.MAPPINGS.META.PRIORITY', {
                    value: mapping.priority,
                  })
                }}
              </span>
            </div>
          </div>

          <div class="flex items-center gap-1 shrink-0">
            <Button
              variant="ghost"
              color="slate"
              size="xs"
              icon="i-lucide-pencil"
              :data-test="`edit-mapping-${mapping.id}`"
              :aria-label="t('FUNNEL_TRACKING.MAPPINGS.EDIT')"
              @click="openEditForm(mapping)"
            />
            <Button
              variant="ghost"
              color="ruby"
              size="xs"
              icon="i-lucide-trash-2"
              :data-test="`delete-mapping-${mapping.id}`"
              :aria-label="t('FUNNEL_TRACKING.MAPPINGS.DELETE')"
              @click="requestDelete(mapping.id)"
            />
          </div>
        </div>

        <div
          v-if="confirmDeleteId === mapping.id"
          data-test="mapping-delete-confirm"
          class="flex flex-wrap items-center justify-between gap-2 pt-2 border-t border-n-weak"
        >
          <span class="text-xs font-medium text-n-ruby-11">
            {{
              t('FUNNEL_TRACKING.MAPPINGS.CONFIRM_DELETE', {
                label: mapping.label_title,
              })
            }}
          </span>
          <div class="flex items-center gap-2">
            <Button
              variant="faded"
              color="slate"
              size="xs"
              :label="t('FUNNEL_TRACKING.MAPPINGS.CONFIRM_NO')"
              @click="cancelDelete"
            />
            <Button
              color="ruby"
              size="xs"
              data-test="confirm-delete-mapping"
              :is-loading="deletingId === mapping.id"
              :label="t('FUNNEL_TRACKING.MAPPINGS.CONFIRM_YES')"
              @click="confirmDelete(mapping.id)"
            />
          </div>
        </div>
      </li>
    </ul>
  </section>
</template>
