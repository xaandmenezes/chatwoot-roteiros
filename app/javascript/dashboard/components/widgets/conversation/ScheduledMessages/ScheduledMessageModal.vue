<script setup>
import { computed, nextTick, onMounted, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'dashboard/composables/store';
import {
  COMPONENT_TYPES,
  MEDIA_FORMATS,
  buildWhatsAppProcessedParams,
  findComponentByType,
  isWhatsAppComplete,
  renderTemplatePreview,
} from '@chatwoot/utils';
import { getTemplateKey } from 'dashboard/helper/templateHelper';
import {
  buildRecurrenceRule,
  buildShortcutDatetime,
  defaultRecurrenceRule,
  filterApprovedWhatsAppTemplates,
  fromAccountDatetimeInput,
  isFutureInTimezone,
  resolveAccountTimezone,
  resolveTransportCapabilities,
  toAccountDatetimeInput,
} from 'dashboard/helper/scheduledMessages';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import Checkbox from 'dashboard/components-next/checkbox/Checkbox.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import ScheduleDateShortcuts from './ScheduleDateShortcuts.vue';
import RecurrenceSelector from './RecurrenceSelector.vue';

const props = defineProps({
  show: {
    type: Boolean,
    default: true,
  },
  conversationId: {
    type: [Number, String],
    required: true,
  },
  inboxId: {
    type: Number,
    default: undefined,
  },
  initialContent: {
    type: String,
    default: '',
  },
  scheduledMessage: {
    type: Object,
    default: null,
  },
  recurringScheduledMessage: {
    type: Object,
    default: null,
  },
});

const emit = defineEmits(['close', 'saved']);

const { t } = useI18n();
const store = useStore();

const dialogRef = ref(null);
const fileInputRef = ref(null);
const isClosingFromParent = ref(false);
const isSubmitting = ref(false);
const errorMessage = ref('');

const messageMode = ref('free');
const content = ref('');
const scheduledAtInput = ref('');
const activeShortcut = ref('');
const holdOnReply = ref(true);
const isRecurring = ref(false);
const recurrenceRule = ref(defaultRecurrenceRule());
const attachmentFile = ref(null);
const existingAttachmentName = ref('');
const removeAttachment = ref(false);
const selectedTemplateKey = ref('');
const processedParams = ref({});

const isEditingRecurring = computed(() =>
  Boolean(props.recurringScheduledMessage?.id)
);
const isEditingSingle = computed(
  () => Boolean(props.scheduledMessage?.id) && !isEditingRecurring.value
);
const activeRecord = computed(
  () => props.recurringScheduledMessage || props.scheduledMessage || null
);

const effectiveInboxId = computed(
  () =>
    props.inboxId ??
    activeRecord.value?.inbox_id ??
    store?.getters?.getSelectedChat?.inbox_id
);

const conversationMeta = computed(
  () =>
    store?.getters?.['scheduledMessages/getMetaByConversation']?.(
      props.conversationId
    ) ||
    store?.getters?.['recurringScheduledMessages/getMetaByConversation']?.(
      props.conversationId
    ) ||
    {}
);

const currentAccount = computed(() => {
  const fromAuth = store?.getters?.getCurrentAccount;
  if (fromAuth && Object.keys(fromAuth).length) return fromAuth;
  const accountId = store?.getters?.getCurrentAccountId;
  return store?.getters?.['accounts/getAccount']?.(accountId) || {};
});

const accountTimezone = computed(() =>
  resolveAccountTimezone(
    conversationMeta.value?.timezone || activeRecord.value?.timezone,
    currentAccount.value?.reporting_timezone
  )
);

const inbox = computed(
  () => store?.getters?.['inboxes/getInbox']?.(effectiveInboxId.value) || {}
);

const rawWhatsAppTemplates = computed(
  () =>
    store?.getters?.['inboxes/getWhatsAppTemplates']?.(
      effectiveInboxId.value
    ) || []
);

const approvedTemplates = computed(() =>
  filterApprovedWhatsAppTemplates(rawWhatsAppTemplates.value)
);

const capabilities = computed(() =>
  resolveTransportCapabilities(
    conversationMeta.value?.capabilities,
    inbox.value,
    rawWhatsAppTemplates.value
  )
);

const selectedTemplate = computed(
  () =>
    approvedTemplates.value.find(
      item => getTemplateKey(item) === selectedTemplateKey.value
    ) || null
);

const templateHeaderComponent = computed(() =>
  selectedTemplate.value
    ? findComponentByType(selectedTemplate.value, COMPONENT_TYPES.HEADER)
    : null
);

const templateBodyComponent = computed(() =>
  selectedTemplate.value
    ? findComponentByType(selectedTemplate.value, COMPONENT_TYPES.BODY)
    : null
);

const templateBodyText = computed(
  () => templateBodyComponent.value?.text || ''
);

const templateHeaderText = computed(() =>
  templateHeaderComponent.value?.format === 'TEXT'
    ? templateHeaderComponent.value?.text || ''
    : ''
);

const hasMediaHeader = computed(() =>
  MEDIA_FORMATS.includes(templateHeaderComponent.value?.format)
);

const isDocumentHeader = computed(
  () => templateHeaderComponent.value?.format?.toLowerCase() === 'document'
);

const headerTextVariableKeys = computed(() =>
  Object.keys(processedParams.value?.header || {}).filter(
    key => !['media_url', 'media_name', 'media_type'].includes(key)
  )
);

const bodyVariableKeys = computed(() =>
  Object.keys(processedParams.value?.body || {})
);

const renderedHeader = computed(() =>
  templateHeaderText.value
    ? renderTemplatePreview(
        templateHeaderText.value,
        processedParams.value?.header || {}
      )
    : ''
);

const renderedTemplateBody = computed(() =>
  templateBodyText.value
    ? renderTemplatePreview(
        templateBodyText.value,
        processedParams.value?.body || {}
      )
    : ''
);

const scheduledAtIso = computed(() =>
  fromAccountDatetimeInput(scheduledAtInput.value, accountTimezone.value)
);

const dialogTitle = computed(() => {
  if (isEditingRecurring.value) {
    return t('SCHEDULED_MESSAGES.FORM.EDIT_RECURRING_TITLE');
  }
  if (isEditingSingle.value) {
    return props.scheduledMessage?.status === 'held'
      ? t('SCHEDULED_MESSAGES.FORM.RESCHEDULE_TITLE')
      : t('SCHEDULED_MESSAGES.FORM.EDIT_TITLE');
  }
  return t('SCHEDULED_MESSAGES.FORM.CREATE_TITLE');
});

const submitLabel = computed(() =>
  activeRecord.value
    ? t('SCHEDULED_MESSAGES.FORM.SUBMIT_SAVE')
    : t('SCHEDULED_MESSAGES.FORM.SUBMIT_SCHEDULE')
);

const extractAttachmentName = attachment => {
  if (!attachment) return '';
  return (
    attachment.file_name ||
    attachment.filename ||
    attachment.name ||
    attachment.data_url?.split('/').pop() ||
    ''
  );
};

const syncTemplateParamsForSelection = (template, existingParams = null) => {
  if (!template) {
    processedParams.value = {};
    return;
  }

  const baseParams = Array.isArray(template.components)
    ? buildWhatsAppProcessedParams(template)
    : {};
  const existing = existingParams?.processed_params || {};

  const merged = { ...baseParams };
  if (baseParams.header || existing.header) {
    merged.header = {
      ...(baseParams.header || {}),
      ...(existing.header || {}),
    };
  }
  if (baseParams.body || existing.body) {
    merged.body = { ...(baseParams.body || {}), ...(existing.body || {}) };
  }
  if (Array.isArray(baseParams.buttons)) {
    merged.buttons = baseParams.buttons.map((button, index) => ({
      ...button,
      ...(existing.buttons?.[index] || {}),
    }));
  }

  processedParams.value = merged;
};

const initializeForm = () => {
  errorMessage.value = '';
  activeShortcut.value = '';
  attachmentFile.value = null;
  removeAttachment.value = false;

  const record = activeRecord.value;
  if (record) {
    content.value = record.content || '';
    holdOnReply.value =
      record.hold_on_reply !== undefined ? Boolean(record.hold_on_reply) : true;
    existingAttachmentName.value = extractAttachmentName(record.attachment);

    const targetUnix = isEditingRecurring.value
      ? record.pending_scheduled_message?.scheduled_at
      : record.scheduled_at;
    scheduledAtInput.value = targetUnix
      ? toAccountDatetimeInput(targetUnix, accountTimezone.value)
      : '';

    isRecurring.value = isEditingRecurring.value;
    recurrenceRule.value = isEditingRecurring.value
      ? {
          ...defaultRecurrenceRule(
            targetUnix || new Date(),
            accountTimezone.value
          ),
          ...(record.recurrence_rule || {}),
        }
      : defaultRecurrenceRule(new Date(), accountTimezone.value);

    const tp = record.template_params;
    if (capabilities.value.approved_templates && tp?.name) {
      messageMode.value = 'template';
      const matched = approvedTemplates.value.find(
        item =>
          item.name === tp.name &&
          String(item.language || '').toLowerCase() ===
            String(tp.language || '').toLowerCase()
      );
      selectedTemplateKey.value = matched ? getTemplateKey(matched) : '';
      syncTemplateParamsForSelection(matched, tp);
    } else {
      messageMode.value = 'free';
      selectedTemplateKey.value = '';
      processedParams.value = {};
    }
    return;
  }

  messageMode.value = 'free';
  content.value = props.initialContent || '';
  scheduledAtInput.value = buildShortcutDatetime(
    'in_1_hour',
    accountTimezone.value
  );
  holdOnReply.value = true;
  isRecurring.value = false;
  recurrenceRule.value = defaultRecurrenceRule(
    new Date(),
    accountTimezone.value
  );
  existingAttachmentName.value = '';
  selectedTemplateKey.value = '';
  processedParams.value = {};
};

const ensureMetaLoaded = () => {
  if (!props.conversationId || !store?.dispatch) return;
  if (conversationMeta.value?.capabilities) return;
  store.dispatch('scheduledMessages/get', props.conversationId).catch(() => {});
};

const openDialog = () => {
  nextTick(() => {
    dialogRef.value?.open?.();
  });
};

const closeDialog = () => {
  isClosingFromParent.value = true;
  dialogRef.value?.close?.();
  isClosingFromParent.value = false;
  emit('close');
};

const handleDialogClose = () => {
  if (isClosingFromParent.value) return;
  emit('close');
};

watch(
  () => props.show,
  visible => {
    if (visible) {
      initializeForm();
      ensureMetaLoaded();
      openDialog();
    } else {
      isClosingFromParent.value = true;
      dialogRef.value?.close?.();
      isClosingFromParent.value = false;
    }
  },
  { immediate: true }
);

watch(
  () => activeRecord.value,
  () => {
    if (props.show) initializeForm();
  }
);

watch(
  () => capabilities.value.approved_templates,
  supported => {
    if (!supported && messageMode.value === 'template') {
      messageMode.value = 'free';
      selectedTemplateKey.value = '';
      processedParams.value = {};
    }
  }
);

onMounted(() => {
  if (props.show) {
    openDialog();
  }
});

const onSelectShortcut = ({ preset, value }) => {
  activeShortcut.value = preset;
  scheduledAtInput.value = value;
  errorMessage.value = '';
};

const onDatetimeInput = event => {
  activeShortcut.value = '';
  scheduledAtInput.value = event.target.value;
  errorMessage.value = '';
};

const onSelectTemplate = event => {
  selectedTemplateKey.value = event.target.value;
  errorMessage.value = '';
  syncTemplateParamsForSelection(selectedTemplate.value);
};

const switchMode = mode => {
  if (!capabilities.value.approved_templates && mode === 'template') return;
  messageMode.value = mode;
  errorMessage.value = '';
  if (mode === 'template' && !selectedTemplateKey.value) {
    const firstTemplate = approvedTemplates.value[0];
    if (firstTemplate) {
      selectedTemplateKey.value = getTemplateKey(firstTemplate);
      syncTemplateParamsForSelection(firstTemplate);
    }
  }
};

const onAttachmentChange = event => {
  const file = event.target.files?.[0] || null;
  attachmentFile.value = file;
  if (file) {
    removeAttachment.value = false;
  }
  errorMessage.value = '';
};

const clearAttachment = () => {
  attachmentFile.value = null;
  if (existingAttachmentName.value) {
    existingAttachmentName.value = '';
    removeAttachment.value = true;
  }
  if (fileInputRef.value) {
    fileInputRef.value.value = '';
  }
};

const updateHeaderParam = (key, value) => {
  processedParams.value = {
    ...processedParams.value,
    header: {
      ...(processedParams.value.header || {}),
      [key]: value,
    },
  };
};

const updateBodyParam = (key, value) => {
  processedParams.value = {
    ...processedParams.value,
    body: {
      ...(processedParams.value.body || {}),
      [key]: value,
    },
  };
};

const updateButtonParam = (index, value) => {
  const buttons = [...(processedParams.value.buttons || [])];
  buttons[index] = { ...(buttons[index] || {}), parameter: value };
  processedParams.value = {
    ...processedParams.value,
    buttons,
  };
};

const validateForm = () => {
  const useTemplate =
    messageMode.value === 'template' && capabilities.value.approved_templates;

  if (useTemplate) {
    if (!selectedTemplate.value) {
      return t('SCHEDULED_MESSAGES.FORM.ERRORS.TEMPLATE_REQUIRED');
    }
    if (
      Array.isArray(selectedTemplate.value.components) &&
      !isWhatsAppComplete(selectedTemplate.value, processedParams.value)
    ) {
      return t('SCHEDULED_MESSAGES.FORM.ERRORS.TEMPLATE_INCOMPLETE');
    }
  } else {
    const hasContent = Boolean(content.value?.trim());
    const hasAttachment = Boolean(
      attachmentFile.value ||
        (existingAttachmentName.value && !removeAttachment.value)
    );
    if (!hasContent && !hasAttachment) {
      return t('SCHEDULED_MESSAGES.FORM.ERRORS.EMPTY_CONTENT');
    }
  }

  const requiresScheduledAt =
    !isEditingRecurring.value || Boolean(scheduledAtInput.value);
  if (requiresScheduledAt) {
    if (!scheduledAtIso.value) {
      return t('SCHEDULED_MESSAGES.FORM.ERRORS.INVALID_DATETIME');
    }
    if (!isFutureInTimezone(scheduledAtInput.value, accountTimezone.value)) {
      return t('SCHEDULED_MESSAGES.FORM.ERRORS.PAST_DATETIME', {
        timezone: accountTimezone.value,
      });
    }
  }

  if (
    isRecurring.value &&
    recurrenceRule.value?.end_type === 'on_date' &&
    !recurrenceRule.value?.end_date
  ) {
    return t('SCHEDULED_MESSAGES.FORM.ERRORS.END_DATE_REQUIRED');
  }

  return '';
};

const extractServerError = error =>
  error?.response?.data?.message ||
  error?.response?.data?.error ||
  error?.response?.data?.errors?.join?.(', ') ||
  error?.message ||
  t('SCHEDULED_MESSAGES.FORM.ERRORS.SAVE_FAILED');

const submitForm = async () => {
  if (isSubmitting.value) return;

  const validationError = validateForm();
  if (validationError) {
    errorMessage.value = validationError;
    return;
  }

  isSubmitting.value = true;
  errorMessage.value = '';

  const useTemplate =
    messageMode.value === 'template' && capabilities.value.approved_templates;

  const basePayload = {
    conversationId: props.conversationId,
    timezone: accountTimezone.value,
    hold_on_reply: holdOnReply.value,
  };

  if (scheduledAtIso.value) {
    basePayload.scheduled_at = scheduledAtIso.value;
  }

  if (useTemplate && selectedTemplate.value) {
    basePayload.content =
      renderedTemplateBody.value ||
      templateBodyText.value ||
      selectedTemplate.value.name;
    basePayload.template_params = {
      name: selectedTemplate.value.name,
      language: selectedTemplate.value.language,
      category: selectedTemplate.value.category,
      namespace: selectedTemplate.value.namespace,
      processed_params: processedParams.value,
    };
  } else {
    basePayload.content = content.value.trim();
    if (activeRecord.value?.template_params) {
      basePayload.template_params = null;
    }
    if (attachmentFile.value) {
      basePayload.attachment = attachmentFile.value;
    } else if (removeAttachment.value) {
      basePayload.remove_attachment = true;
    }
  }

  try {
    let record;
    let kind = 'single';

    if (isEditingRecurring.value) {
      kind = 'recurring';
      record = await store.dispatch('recurringScheduledMessages/update', {
        ...basePayload,
        id: props.recurringScheduledMessage.id,
        recurrence_rule: buildRecurrenceRule(
          recurrenceRule.value,
          scheduledAtIso.value || new Date(),
          accountTimezone.value
        ),
      });
    } else if (isRecurring.value) {
      kind = 'recurring';
      record = await store.dispatch('recurringScheduledMessages/create', {
        ...basePayload,
        recurrence_rule: buildRecurrenceRule(
          recurrenceRule.value,
          scheduledAtIso.value || new Date(),
          accountTimezone.value
        ),
      });
    } else if (isEditingSingle.value) {
      record = await store.dispatch('scheduledMessages/update', {
        ...basePayload,
        id: props.scheduledMessage.id,
      });
    } else {
      record = await store.dispatch('scheduledMessages/create', basePayload);
    }

    emit('saved', {
      type: kind,
      record,
      usedInitialContent:
        Boolean(props.initialContent) &&
        !useTemplate &&
        content.value.trim() === props.initialContent.trim(),
    });
    closeDialog();
  } catch (error) {
    errorMessage.value = extractServerError(error);
  } finally {
    isSubmitting.value = false;
  }
};
</script>

<template>
  <div>
    <Dialog
      v-if="show"
      ref="dialogRef"
      :title="dialogTitle"
      :show-cancel-button="false"
      :show-confirm-button="false"
      :disable-close="isSubmitting"
      overflow-y-auto
      width="xl"
      @close="handleDialogClose"
    >
      <div class="flex flex-col gap-4">
        <div
          class="flex items-center gap-2 rounded-lg bg-n-alpha-1 px-3 py-2 text-xs font-medium text-n-slate-11"
          data-test="account-timezone-badge"
        >
          <Icon icon="i-lucide-clock" class="size-4 shrink-0 text-n-blue-11" />
          <span>
            {{
              t('SCHEDULED_MESSAGES.TIMEZONE_LABEL', {
                timezone: accountTimezone,
              })
            }}
          </span>
        </div>

        <div
          v-if="capabilities.approved_templates"
          class="flex gap-2 rounded-lg bg-n-alpha-1 p-1"
          data-test="message-mode-switcher"
        >
          <button
            type="button"
            data-test="mode-free"
            class="flex-1 rounded-md px-3 py-1.5 text-xs font-medium transition-colors"
            :class="
              messageMode === 'free'
                ? 'bg-n-solid-active text-n-slate-12 shadow-sm'
                : 'text-n-slate-11 hover:text-n-slate-12'
            "
            @click="switchMode('free')"
          >
            {{ t('SCHEDULED_MESSAGES.FORM.MODE_FREE') }}
          </button>
          <button
            type="button"
            data-test="mode-template"
            class="flex-1 rounded-md px-3 py-1.5 text-xs font-medium transition-colors"
            :class="
              messageMode === 'template'
                ? 'bg-n-solid-active text-n-slate-12 shadow-sm'
                : 'text-n-slate-11 hover:text-n-slate-12'
            "
            @click="switchMode('template')"
          >
            {{ t('SCHEDULED_MESSAGES.FORM.MODE_TEMPLATE') }}
          </button>
        </div>

        <div
          v-else
          class="flex items-start gap-2 rounded-lg border border-n-weak bg-n-alpha-1 px-3 py-2 text-xs text-n-slate-11"
          data-test="free-only-capability-note"
        >
          <Icon icon="i-lucide-info" class="mt-0.5 size-4 shrink-0" />
          <span>
            {{
              t('SCHEDULED_MESSAGES.FORM.CHANNEL_CAPABILITY_FREE_ONLY', {
                transport: capabilities.transport,
              })
            }}
          </span>
        </div>

        <div
          v-if="messageMode === 'template' && capabilities.approved_templates"
          class="flex flex-col gap-3"
          data-test="template-mode-section"
        >
          <label
            class="flex flex-col gap-1 text-xs font-medium text-n-slate-11"
          >
            <span>{{
              t('SCHEDULED_MESSAGES.FORM.TEMPLATE_SELECT_LABEL')
            }}</span>
            <select
              :value="selectedTemplateKey"
              data-test="approved-template-select"
              class="h-10 w-full rounded-lg border border-n-weak bg-n-surface-1 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
              @change="onSelectTemplate"
            >
              <option value="" disabled>
                {{ t('SCHEDULED_MESSAGES.FORM.TEMPLATE_SELECT_PLACEHOLDER') }}
              </option>
              <option
                v-for="template in approvedTemplates"
                :key="getTemplateKey(template)"
                :value="getTemplateKey(template)"
              >
                {{ `${template.name} (${template.language})` }}
              </option>
            </select>
          </label>

          <p
            v-if="!approvedTemplates.length"
            class="m-0 text-xs text-n-slate-11"
          >
            {{ t('SCHEDULED_MESSAGES.FORM.TEMPLATE_EMPTY') }}
          </p>

          <div
            v-if="selectedTemplate"
            class="flex flex-col gap-3 rounded-lg border border-n-weak bg-n-alpha-1 p-3"
          >
            <div class="flex flex-col gap-1">
              <span class="text-xs font-medium text-n-slate-11">
                {{ t('SCHEDULED_MESSAGES.FORM.TEMPLATE_PREVIEW_LABEL') }}
              </span>
              <p
                v-if="renderedHeader"
                class="m-0 text-sm font-medium whitespace-pre-wrap text-n-slate-12"
              >
                {{ renderedHeader }}
              </p>
              <p class="m-0 text-sm whitespace-pre-wrap text-n-slate-12">
                {{ renderedTemplateBody || selectedTemplate.name }}
              </p>
            </div>

            <div v-if="hasMediaHeader" class="flex flex-col gap-2">
              <Input
                :model-value="processedParams.header?.media_url || ''"
                type="url"
                size="sm"
                :label="
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_MEDIA_URL_LABEL', {
                    format: templateHeaderComponent?.format || '',
                  })
                "
                @update:model-value="val => updateHeaderParam('media_url', val)"
              />
              <Input
                v-if="isDocumentHeader"
                :model-value="processedParams.header?.media_name || ''"
                type="text"
                size="sm"
                :label="
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_DOCUMENT_NAME_LABEL')
                "
                @update:model-value="
                  val => updateHeaderParam('media_name', val)
                "
              />
            </div>

            <div
              v-if="headerTextVariableKeys.length"
              class="flex flex-col gap-2"
            >
              <span class="text-xs font-medium text-n-slate-11">
                {{
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_HEADER_VARIABLES_LABEL')
                }}
              </span>
              <Input
                v-for="key in headerTextVariableKeys"
                :key="`header-${key}`"
                :model-value="processedParams.header?.[key] || ''"
                type="text"
                size="sm"
                :placeholder="
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_VARIABLE_PLACEHOLDER', {
                    variable: key,
                  })
                "
                :data-test="`template-header-var-${key}`"
                @update:model-value="val => updateHeaderParam(key, val)"
              />
            </div>

            <div v-if="bodyVariableKeys.length" class="flex flex-col gap-2">
              <span class="text-xs font-medium text-n-slate-11">
                {{ t('SCHEDULED_MESSAGES.FORM.TEMPLATE_VARIABLES_LABEL') }}
              </span>
              <Input
                v-for="key in bodyVariableKeys"
                :key="`body-${key}`"
                :model-value="processedParams.body?.[key] || ''"
                type="text"
                size="sm"
                :placeholder="
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_VARIABLE_PLACEHOLDER', {
                    variable: key,
                  })
                "
                :data-test="`template-body-var-${key}`"
                @update:model-value="val => updateBodyParam(key, val)"
              />
            </div>

            <div
              v-if="processedParams.buttons?.length"
              class="flex flex-col gap-2"
            >
              <span class="text-xs font-medium text-n-slate-11">
                {{ t('SCHEDULED_MESSAGES.FORM.TEMPLATE_BUTTON_PARAMS_LABEL') }}
              </span>
              <Input
                v-for="(button, index) in processedParams.buttons"
                :key="`button-${index}`"
                :model-value="button.parameter || ''"
                type="text"
                size="sm"
                :placeholder="
                  t('SCHEDULED_MESSAGES.FORM.TEMPLATE_VARIABLE_PLACEHOLDER', {
                    variable: index + 1,
                  })
                "
                @update:model-value="val => updateButtonParam(index, val)"
              />
            </div>
          </div>
        </div>

        <div v-else class="flex flex-col gap-3" data-test="free-mode-section">
          <TextArea
            v-model="content"
            :label="t('SCHEDULED_MESSAGES.FORM.CONTENT_LABEL')"
            :placeholder="t('SCHEDULED_MESSAGES.FORM.CONTENT_PLACEHOLDER')"
            :max-length="4096"
            auto-height
            data-test="scheduled-message-content"
          />

          <div class="flex flex-col gap-1.5">
            <span class="text-xs font-medium text-n-slate-11">
              {{ t('SCHEDULED_MESSAGES.FORM.ATTACHMENT_LABEL') }}
            </span>
            <div class="flex flex-wrap items-center gap-2">
              <input
                ref="fileInputRef"
                type="file"
                data-test="scheduled-attachment-input"
                class="text-xs text-n-slate-11 file:me-2 file:rounded-md file:border-0 file:bg-n-alpha-2 file:px-2.5 file:py-1 file:text-xs file:font-medium file:text-n-slate-12"
                @change="onAttachmentChange"
              />
              <Button
                v-if="attachmentFile || existingAttachmentName"
                type="button"
                size="xs"
                variant="faded"
                color="ruby"
                :label="t('SCHEDULED_MESSAGES.FORM.ATTACHMENT_REMOVE')"
                @click="clearAttachment"
              />
            </div>
            <span
              v-if="!attachmentFile && existingAttachmentName"
              class="text-xs text-n-slate-11"
            >
              {{
                t('SCHEDULED_MESSAGES.FORM.EXISTING_ATTACHMENT', {
                  name: existingAttachmentName,
                })
              }}
            </span>
          </div>
        </div>

        <ScheduleDateShortcuts
          :timezone="accountTimezone"
          :active-preset="activeShortcut"
          :disabled="isSubmitting"
          @select="onSelectShortcut"
        />

        <label class="flex flex-col gap-1 text-xs font-medium text-n-slate-11">
          <span>
            {{
              t('SCHEDULED_MESSAGES.FORM.SCHEDULE_AT_LABEL', {
                timezone: accountTimezone,
              })
            }}
          </span>
          <input
            :value="scheduledAtInput"
            type="datetime-local"
            data-test="scheduled-at-input"
            class="h-10 w-full rounded-lg border border-n-weak bg-n-surface-1 px-3 text-sm text-n-slate-12 focus:border-n-brand focus:outline-none"
            @input="onDatetimeInput"
          />
        </label>

        <RecurrenceSelector
          v-if="capabilities.recurrence && !isEditingSingle"
          :enabled="isRecurring"
          :model-value="recurrenceRule"
          :reference-date="scheduledAtIso || new Date()"
          :timezone="accountTimezone"
          :hide-toggle="isEditingRecurring"
          :disabled="isSubmitting"
          @update:enabled="val => (isRecurring = val)"
          @update:model-value="val => (recurrenceRule = val)"
        />

        <label
          class="flex items-start gap-2.5 rounded-lg border border-n-weak bg-n-alpha-1 p-3 text-xs text-n-slate-12 cursor-pointer"
        >
          <Checkbox
            v-model="holdOnReply"
            class="mt-0.5 shrink-0"
            data-test="hold-on-reply-checkbox"
          />
          <span class="leading-relaxed">
            {{ t('SCHEDULED_MESSAGES.FORM.HOLD_ON_REPLY_LABEL') }}
          </span>
        </label>

        <Banner
          v-if="errorMessage"
          color="ruby"
          role="alert"
          data-test="scheduled-form-error"
        >
          {{ errorMessage }}
        </Banner>
      </div>

      <template #footer>
        <div class="flex items-center justify-end gap-3 w-full">
          <Button
            variant="faded"
            color="slate"
            type="button"
            :label="t('SCHEDULED_MESSAGES.FORM.CANCEL_BUTTON')"
            :disabled="isSubmitting"
            @click="closeDialog"
          />
          <Button
            type="button"
            :label="submitLabel"
            :is-loading="isSubmitting"
            :disabled="isSubmitting"
            data-test="submit-scheduled-message"
            @click="submitForm"
          />
        </div>
      </template>
    </Dialog>
  </div>
</template>
