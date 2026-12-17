<script setup>
import { computed, ref } from 'vue';
import { useRoute } from 'vue-router';
import { useStore } from 'vuex';
import { useElementSize } from '@vueuse/core';
import BackButton from '../BackButton.vue';
import InboxName from '../InboxName.vue';
import MoreActions from './MoreActions.vue';
import Avatar from 'next/avatar/Avatar.vue';
import SLACardLabel from './components/SLACardLabel.vue';
import ConversationCallButton from './ConversationCallButton.vue';
import ConversationLabels from 'dashboard/components-next/Conversation/ConversationLabels.vue';
import LeadTemperatureBadge from 'dashboard/components-next/Conversation/LeadTemperatureBadge.vue';
import ConversationFunnelStageSelector from 'dashboard/components-next/Conversation/ConversationFunnelStageSelector.vue';
import ContactTravelDates from 'dashboard/components-next/Contacts/ContactTravelDates.vue';
import wootConstants from 'dashboard/constants/globals';
import { conversationListPageURL } from 'dashboard/helper/URLHelper';
import { snoozedReopenTime } from 'dashboard/helper/snoozeHelpers';
import { hasTravelDates } from 'dashboard/helper/travelDates';
import { useInbox } from 'dashboard/composables/useInbox';
import { useAlert } from 'dashboard/composables';
import { useI18n } from 'vue-i18n';
import { copyTextToClipboard } from 'shared/helpers/clipboard';

const props = defineProps({
  chat: {
    type: Object,
    default: () => ({}),
  },
  showBackButton: {
    type: Boolean,
    default: false,
  },
});

const { t } = useI18n();
const store = useStore();
const route = useRoute();
const conversationHeader = ref(null);
const { width } = useElementSize(conversationHeader);
const { isAWebWidgetInbox, isAnEmailChannel } = useInbox();

const currentChat = computed(() => store.getters.getSelectedChat);
const accountId = computed(() => store.getters.getCurrentAccountId);

const chatMetadata = computed(() => props.chat.meta);
const hasLabels = computed(
  () => props.chat.labels?.length > 0 || props.chat.contact_labels?.length > 0
);

const backButtonUrl = computed(() => {
  const {
    params: { inbox_id: inboxId, label, teamId, id: customViewId },
    name,
  } = route;

  const conversationTypeMap = {
    conversation_through_mentions: 'mention',
    conversation_through_participating: 'participating',
    conversation_through_unattended: 'unattended',
    conversation_through_whatsapp_groups:
      wootConstants.CONVERSATION_TYPE.WHATSAPP_GROUPS,
  };
  if (
    props.chat.whatsapp_group &&
    ['inbox_conversation', 'conversation_through_inbox'].includes(name)
  ) {
    return conversationListPageURL({
      accountId: accountId.value,
      conversationType: wootConstants.CONVERSATION_TYPE.WHATSAPP_GROUPS,
    });
  }
  return conversationListPageURL({
    accountId: accountId.value,
    inboxId,
    label,
    teamId,
    conversationType: conversationTypeMap[name],
    customViewId,
  });
});

const isHMACVerified = computed(() => {
  if (!isAWebWidgetInbox.value) {
    return true;
  }
  return chatMetadata.value.hmac_verified;
});

const mailSubject = computed(() => {
  if (!isAnEmailChannel.value) return '';
  return props.chat.additional_attributes?.mail_subject;
});

const currentContact = computed(() =>
  store.getters['contacts/getContact'](props.chat.meta.sender.id)
);

const assignedAgent = computed(
  () => props.chat?.meta?.assignee || currentChat.value?.meta?.assignee || null
);

const contactCustomAttributes = computed(
  () =>
    currentContact.value?.custom_attributes ||
    props.chat.meta?.sender?.custom_attributes ||
    {}
);

const showTravelDates = computed(() =>
  hasTravelDates(contactCustomAttributes.value)
);

const isSnoozed = computed(
  () => currentChat.value.status === wootConstants.STATUS_TYPE.SNOOZED
);

const snoozedDisplayText = computed(() => {
  const { snoozed_until: snoozedUntil } = currentChat.value;
  if (snoozedUntil) {
    return `${t('CONVERSATION.HEADER.SNOOZED_UNTIL')} ${snoozedReopenTime(snoozedUntil)}`;
  }
  return t('CONVERSATION.HEADER.SNOOZED_UNTIL_NEXT_REPLY');
});

const inbox = computed(() => {
  const { inbox_id: inboxId } = props.chat;
  return store.getters['inboxes/getInbox'](inboxId);
});

const hasMultipleInboxes = computed(
  () => store.getters['inboxes/getInboxes'].length > 1
);

const hasSlaPolicyId = computed(
  () => props.chat?.applied_sla?.id && !currentContact.value?.blocked
);

const conversationId = computed(() => props.chat?.id ?? currentChat.value?.id);

const leadTemperature = computed(
  () =>
    props.chat?.custom_attributes?.temperatura_lead ??
    currentChat.value?.custom_attributes?.temperatura_lead ??
    ''
);

const funnelStageId = computed(
  () =>
    props.chat?.psr_funnel_stage_id ??
    currentChat.value?.psr_funnel_stage_id ??
    null
);

const copyConversationId = async () => {
  try {
    await copyTextToClipboard(String(props.chat.id));
    useAlert(t('CONVERSATION.HEADER.COPY_ID_SUCCESS'));
  } catch (error) {
    // error
  }
};
</script>

<template>
  <div
    ref="conversationHeader"
    class="flex flex-col gap-3 items-center justify-between flex-1 w-full min-w-0 xl:flex-row px-3 pt-3 pb-2 h-24 xl:h-12"
  >
    <div
      class="flex items-center justify-start w-full xl:w-auto max-w-full min-w-0 xl:flex-1"
    >
      <BackButton
        v-if="showBackButton"
        :back-url="backButtonUrl"
        class="me-2"
      />
      <Avatar
        :name="currentContact.name"
        :src="currentContact.thumbnail"
        :size="32"
        :status="currentContact.availability_status"
        hide-offline-status
      />
      <div
        class="flex flex-1 flex-col items-start min-w-0 ms-2 overflow-hidden"
      >
        <div class="flex flex-row items-center w-full min-w-0 gap-1">
          <span
            class="min-w-0 text-sm font-medium truncate leading-tight text-n-slate-12"
          >
            {{ currentContact.name }}
          </span>
          <fluent-icon
            v-if="!isHMACVerified"
            v-tooltip="$t('CONVERSATION.UNVERIFIED_SESSION')"
            size="14"
            class="text-n-amber-10 my-0 mx-0 min-w-[14px] flex-shrink-0"
            icon="warning"
          />
          <ConversationLabels
            v-if="hasLabels"
            :key="chat.id"
            :conversation-labels="chat.labels"
            :contact-labels="chat.contact_labels"
            class="min-w-12 max-w-[55%] flex-1"
          />
        </div>

        <div
          class="flex items-center max-w-full gap-1 overflow-hidden text-xs conversation--header--actions text-n-slate-11 text-ellipsis whitespace-nowrap"
        >
          <button
            type="button"
            class="truncate shrink-0 text-label-small text-n-slate-11 hover:text-n-slate-12 !p-0 cucursor-pointer"
            @click="copyConversationId"
          >
            {{ `#${chat.id}` }}
          </button>
          <span v-if="assignedAgent?.name" class="shrink-0">•</span>
          <span
            v-if="assignedAgent?.name"
            v-tooltip.top="
              $t('CONTACT_PANEL.RESPONSIBLE_AGENT', {
                name: assignedAgent.name,
              })
            "
            data-testid="header-assignee-badge"
            class="inline-flex items-center gap-1 min-w-0 max-w-40 shrink-0 text-label-small text-n-slate-12 font-medium"
          >
            <Avatar
              :name="assignedAgent.name"
              :src="assignedAgent.thumbnail || assignedAgent.avatar_url"
              :size="16"
              rounded-full
              class="flex-shrink-0"
            />
            <span class="truncate">{{ assignedAgent.name }}</span>
          </span>
          <span v-if="showTravelDates" class="shrink-0">•</span>
          <ContactTravelDates
            v-if="showTravelDates"
            :custom-attributes="contactCustomAttributes"
            variant="header"
          />
          <span v-if="hasMultipleInboxes">•</span>
          <InboxName v-if="hasMultipleInboxes" :inbox="inbox" class="!mx-0" />
          <span v-if="mailSubject">•</span>
          <span
            v-if="mailSubject"
            v-tooltip="mailSubject"
            class="flex-1 min-w-16 truncate text-label-small text-n-slate-11"
          >
            {{ mailSubject }}
          </span>
          <span v-if="isSnoozed">•</span>
          <span
            v-if="isSnoozed"
            class="min-w-0 truncate font-medium text-n-amber-10 shrink-0"
          >
            {{ snoozedDisplayText }}
          </span>
        </div>
      </div>
    </div>
    <div
      class="flex flex-row items-center justify-start xl:justify-end flex-shrink-0 gap-2 w-full xl:w-auto header-actions-wrap"
    >
      <LeadTemperatureBadge
        v-if="conversationId"
        :value="leadTemperature"
        :conversation-id="conversationId"
        editable
      />
      <ConversationFunnelStageSelector
        v-if="conversationId"
        :conversation-id="conversationId"
        :stage-id="funnelStageId"
      />
      <SLACardLabel
        v-if="hasSlaPolicyId"
        :chat="chat"
        show-extended-info
        :parent-width="width"
        class="hidden md:flex"
      />
      <ConversationCallButton :inbox="inbox" :chat="currentChat" />
      <MoreActions :conversation-id="currentChat.id" />
    </div>
  </div>
</template>
