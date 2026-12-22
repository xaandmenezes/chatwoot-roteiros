<script>
import { useAlert } from 'dashboard/composables';
import { mapGetters } from 'vuex';
import { useMessageFormatter } from 'shared/composables/useMessageFormatter';
import ContextMenu from 'dashboard/components/ui/ContextMenu.vue';
import AddCannedModal from 'dashboard/routes/dashboard/settings/canned/AddCanned.vue';
import { useSnakeCase } from 'dashboard/composables/useTransformKeys';
import { copyTextToClipboard } from 'shared/helpers/clipboard';
import { parseAPIErrorResponse } from 'dashboard/store/utils/api';
import { conversationUrl, frontendURL } from '../../../helper/URLHelper';
import {
  ACCOUNT_EVENTS,
  CONVERSATION_EVENTS,
} from '../../../helper/AnalyticsHelper/events';
import MenuItem from '../../../components/widgets/conversation/contextMenu/menuItem.vue';
import { useTrack } from 'dashboard/composables';
import NextButton from 'dashboard/components-next/button/Button.vue';
import ReportCaptainMessageDialog from './ReportCaptainMessageDialog.vue';
import EditMessageDialog from './EditMessageDialog.vue';
import ForwardMessageDialog from './ForwardMessageDialog.vue';

import RyzeDeleteMessageDialog from './RyzeDeleteMessageDialog.vue';
import SaveStickerDialog from 'dashboard/components/widgets/conversation/Stickers/SaveStickerDialog.vue';

export default {
  components: {
    AddCannedModal,
    EditMessageDialog,
    ForwardMessageDialog,
    RyzeDeleteMessageDialog,
    SaveStickerDialog,
    MenuItem,
    ContextMenu,
    NextButton,
    ReportCaptainMessageDialog,
  },
  props: {
    message: {
      type: Object,
      required: true,
    },
    isOpen: {
      type: Boolean,
      default: false,
    },
    enabledOptions: {
      type: Object,
      default: () => ({}),
    },
    contextMenuPosition: {
      type: Object,
      default: () => ({}),
    },
    hideButton: {
      type: Boolean,
      default: false,
    },
  },
  emits: ['open', 'close', 'replyTo', 'forwardEmail', 'selectMessages'],
  setup() {
    const { getPlainText } = useMessageFormatter();

    return {
      getPlainText,
    };
  },
  data() {
    return {
      isCannedResponseModalOpen: false,
      isEditDialogOpen: false,
      isForwardDialogOpen: false,
      showDeleteModal: false,
      showSaveStickerDialog: false,
    };
  },
  computed: {
    ...mapGetters({
      getAccount: 'accounts/getAccount',
      currentAccountId: 'getCurrentAccountId',
      getUISettings: 'getUISettings',
    }),
    plainTextContent() {
      return this.getPlainText(this.messageContent);
    },
    conversationId() {
      return this.message.conversation_id ?? this.message.conversationId;
    },
    messageId() {
      return this.message.id;
    },
    messageContent() {
      return this.message.content;
    },
    contentAttributes() {
      return useSnakeCase(
        this.message.content_attributes ?? this.message.contentAttributes
      );
    },
    stickerPreviewUrl() {
      const [firstAttachment] = this.message.attachments || [];
      return firstAttachment?.dataUrl ?? firstAttachment?.data_url ?? '';
    },
  },
  methods: {
    async copyLinkToMessage() {
      const fullConversationURL =
        window.chatwootConfig.hostURL +
        frontendURL(
          conversationUrl({
            id: this.conversationId,
            accountId: this.currentAccountId,
          })
        );
      await copyTextToClipboard(
        `${fullConversationURL}?messageId=${this.messageId}`
      );
      useAlert(this.$t('CONVERSATION.CONTEXT_MENU.LINK_COPIED'));
      this.handleClose();
    },
    async handleCopy() {
      await copyTextToClipboard(this.plainTextContent);
      useAlert(this.$t('CONTACT_PANEL.COPY_SUCCESSFUL'));
      this.handleClose();
    },
    showCannedResponseModal() {
      useTrack(ACCOUNT_EVENTS.ADDED_TO_CANNED_RESPONSE);
      this.isCannedResponseModalOpen = true;
    },
    hideCannedResponseModal() {
      this.isCannedResponseModalOpen = false;
      this.handleClose();
    },
    handleOpen(e) {
      this.$emit('open', e);
    },
    handleClose(e) {
      this.$emit('close', e);
    },
    async handleTranslate() {
      const { locale: accountLocale } = this.getAccount(this.currentAccountId);
      const agentLocale = this.getUISettings?.locale;
      const targetLanguage = agentLocale || accountLocale || 'en';
      try {
        await this.$store.dispatch('translateMessage', {
          conversationId: this.conversationId,
          messageId: this.messageId,
          targetLanguage,
        });
        useTrack(CONVERSATION_EVENTS.TRANSLATE_A_MESSAGE);
      } catch (error) {
        useAlert(parseAPIErrorResponse(error));
      }
      this.handleClose();
    },
    handleReplyTo() {
      this.$emit('replyTo', this.message);
      this.handleClose();
    },
    handleForwardEmail() {
      this.$emit('forwardEmail');
      this.handleClose();
    },
    openForwardDialog() {
      this.handleClose();
      this.isForwardDialogOpen = true;
    },
    selectMessages() {
      this.handleClose();
      this.$emit('selectMessages');
    },
    closeForwardDialog() {
      this.isForwardDialogOpen = false;
      this.$nextTick(() => this.$refs.menuButton?.$el?.focus());
    },
    openEditDialog() {
      this.handleClose();
      this.isEditDialogOpen = true;
      this.$nextTick(() => this.$refs.editDialog?.open());
    },
    closeEditDialog() {
      this.isEditDialogOpen = false;
      this.$nextTick(() => this.$refs.menuButton?.$el?.focus());
    },
    updateMessage(message) {
      this.$store.dispatch('updateMessage', message);
    },
    refreshPendingEdit(payload) {
      this.$store.dispatch('refreshPendingEdit', payload);
    },
    refreshPendingDeletion() {
      this.$store.dispatch('refreshPendingDeletion', {
        conversationId: this.conversationId,
        messageId: this.messageId,
      });
    },
    openDeleteModal() {
      this.handleClose();
      this.showDeleteModal = true;
      this.$nextTick(() => this.$refs.ryzeDeleteDialog?.open());
    },
    async confirmDeletion() {
      try {
        await this.$store.dispatch('deleteMessage', {
          conversationId: this.conversationId,
          messageId: this.messageId,
        });
        useAlert(this.$t('CONVERSATION.SUCCESS_DELETE_MESSAGE'));
        this.handleClose();
      } catch (error) {
        useAlert(this.$t('CONVERSATION.FAIL_DELETE_MESSSAGE'));
      }
    },
    closeDeleteModal() {
      this.showDeleteModal = false;
      this.$nextTick(() => this.$refs.menuButton?.$el?.focus());
    },
    openReportDialog() {
      this.handleClose();
      this.$refs.reportDialog?.open();
    },
    openSaveStickerDialog() {
      this.handleClose();
      this.showSaveStickerDialog = true;
    },
    closeSaveStickerDialog() {
      this.showSaveStickerDialog = false;
      this.$nextTick(() => this.$refs.menuButton?.$el?.focus());
    },
  },
};
</script>

<template>
  <div class="context-menu">
    <!-- Add To Canned Responses -->
    <woot-modal
      v-if="isCannedResponseModalOpen && enabledOptions['cannedResponse']"
      v-model:show="isCannedResponseModalOpen"
      :on-close="hideCannedResponseModal"
    >
      <AddCannedModal
        :response-content="plainTextContent"
        :on-close="hideCannedResponseModal"
      />
    </woot-modal>
    <!-- Confirm Deletion -->
    <RyzeDeleteMessageDialog
      v-if="
        showDeleteModal &&
        enabledOptions.delete &&
        enabledOptions.ryzeDeleteScopes
      "
      ref="ryzeDeleteDialog"
      :message-id="messageId"
      :conversation-id="conversationId"
      :created-at="message.createdAt"
      :can-delete-for-everyone="!!enabledOptions.edit"
      @close="closeDeleteModal"
      @confirmed="updateMessage"
      @pending="refreshPendingDeletion"
    />
    <woot-delete-modal
      v-else-if="showDeleteModal && enabledOptions.delete"
      v-model:show="showDeleteModal"
      class="context-menu--delete-modal"
      :on-close="closeDeleteModal"
      :on-confirm="confirmDeletion"
      :title="$t('CONVERSATION.CONTEXT_MENU.DELETE_CONFIRMATION.TITLE')"
      :message="$t('CONVERSATION.CONTEXT_MENU.DELETE_CONFIRMATION.MESSAGE')"
      :confirm-text="$t('CONVERSATION.CONTEXT_MENU.DELETE_CONFIRMATION.DELETE')"
      :reject-text="$t('CONVERSATION.CONTEXT_MENU.DELETE_CONFIRMATION.CANCEL')"
    />
    <NextButton
      v-if="!hideButton"
      ref="menuButton"
      ghost
      slate
      sm
      icon="i-lucide-ellipsis-vertical"
      class="motion-safe:transition-opacity [@media(hover:hover)]:opacity-0 group-hover/context-menu:opacity-100 focus-visible:opacity-100"
      :aria-label="$t('CONVERSATION.CONTEXT_MENU.MESSAGE_ACTIONS')"
      :aria-expanded="isOpen"
      @click="handleOpen"
    />
    <ContextMenu
      v-if="isOpen && !isCannedResponseModalOpen"
      :x="contextMenuPosition.x"
      :y="contextMenuPosition.y"
      @close="handleClose"
    >
      <div class="menu-container">
        <MenuItem
          v-if="enabledOptions.forward"
          :option="{
            icon: 'arrow-forward',
            label: $t('CONVERSATION.CONTEXT_MENU.FORWARD.TITLE'),
          }"
          variant="icon"
          tabindex="0"
          @click.stop="openForwardDialog"
          @keydown.enter.stop.prevent="openForwardDialog"
          @keydown.space.stop.prevent="openForwardDialog"
        />
        <MenuItem
          v-if="enabledOptions.forward"
          :option="{
            icon: 'checkmark',
            label: $t('CONVERSATION.CONTEXT_MENU.FORWARD.SELECT'),
          }"
          variant="icon"
          tabindex="0"
          @click.stop="selectMessages"
          @keydown.enter.stop.prevent="selectMessages"
          @keydown.space.stop.prevent="selectMessages"
        />
        <MenuItem
          v-if="enabledOptions['forwardEmail']"
          :option="{
            icon: 'arrow-forward',
            label: $t('CONVERSATION.CONTEXT_MENU.FORWARD_EMAIL'),
          }"
          variant="icon"
          @click.stop="handleForwardEmail"
        />
        <MenuItem
          v-if="enabledOptions['replyTo']"
          :option="{
            icon: 'arrow-reply',
            label: $t('CONVERSATION.CONTEXT_MENU.REPLY_TO'),
          }"
          variant="icon"
          @click.stop="handleReplyTo"
        />
        <MenuItem
          v-if="enabledOptions['copy']"
          :option="{
            icon: 'clipboard',
            label: $t('CONVERSATION.CONTEXT_MENU.COPY'),
          }"
          variant="icon"
          @click.stop="handleCopy"
        />
        <MenuItem
          v-if="enabledOptions['translate']"
          :option="{
            icon: 'translate',
            label: $t('CONVERSATION.CONTEXT_MENU.TRANSLATE'),
          }"
          variant="icon"
          @click.stop="handleTranslate"
        />
        <hr />
        <MenuItem
          v-if="enabledOptions['copyLink']"
          :option="{
            icon: 'link',
            label: $t('CONVERSATION.CONTEXT_MENU.COPY_PERMALINK'),
          }"
          variant="icon"
          @click.stop="copyLinkToMessage"
        />
        <MenuItem
          v-if="enabledOptions['cannedResponse']"
          :option="{
            icon: 'comment-add',
            label: $t('CONVERSATION.CONTEXT_MENU.CREATE_A_CANNED_RESPONSE'),
          }"
          variant="icon"
          @click.stop="showCannedResponseModal"
        />
        <MenuItem
          v-if="enabledOptions['saveSticker']"
          :option="{
            icon: 'save',
            label: $t('CONVERSATION.CONTEXT_MENU.SAVE_STICKER'),
          }"
          variant="icon"
          @click.stop="openSaveStickerDialog"
        />
        <hr v-if="enabledOptions['report']" />
        <MenuItem
          v-if="enabledOptions['report']"
          :option="{
            icon: 'warning',
            label: $t('CONVERSATION.CONTEXT_MENU.REPORT_MESSAGE.LABEL'),
          }"
          variant="icon"
          @click.stop="openReportDialog"
        />
        <MenuItem
          v-if="enabledOptions['edit']"
          :option="{
            icon: 'edit',
            label: $t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.ACTION'),
          }"
          variant="icon"
          tabindex="0"
          class="focus-visible:outline focus-visible:outline-2 focus-visible:outline-n-brand"
          @click.stop="openEditDialog"
          @keydown.enter.stop.prevent="openEditDialog"
          @keydown.space.stop.prevent="openEditDialog"
        />
        <hr v-if="enabledOptions['delete']" />
        <MenuItem
          v-if="enabledOptions['delete']"
          :option="{
            icon: 'delete',
            label: $t('CONVERSATION.CONTEXT_MENU.DELETE'),
          }"
          variant="icon"
          tabindex="0"
          @keydown.enter.stop.prevent="openDeleteModal"
          @keydown.space.stop.prevent="openDeleteModal"
          @click.stop="openDeleteModal"
        />
      </div>
    </ContextMenu>
    <ForwardMessageDialog
      v-if="isForwardDialogOpen && enabledOptions.forward"
      :key="messageId"
      :message-id="messageId"
      :conversation-id="conversationId"
      @close="closeForwardDialog"
    />
    <EditMessageDialog
      v-if="isEditDialogOpen"
      ref="editDialog"
      :message-id="messageId"
      :conversation-id="conversationId"
      :original-content="message.originalContent"
      @close="closeEditDialog"
      @confirmed="updateMessage"
      @pending="refreshPendingEdit"
    />
    <ReportCaptainMessageDialog
      v-if="enabledOptions['report']"
      ref="reportDialog"
      :message-id="messageId"
    />
    <SaveStickerDialog
      v-if="showSaveStickerDialog"
      :conversation-id="conversationId"
      :message-id="messageId"
      :image-url="stickerPreviewUrl"
      @close="closeSaveStickerDialog"
      @saved="closeSaveStickerDialog"
    />
  </div>
</template>

<style lang="scss" scoped>
.menu-container {
  @apply p-1 bg-n-background shadow-xl rounded-md;

  hr:first-child {
    @apply hidden;
  }

  hr {
    @apply m-1 border-b border-solid border-n-strong;
  }
}

.context-menu--delete-modal {
  :deep(.modal-container) {
    @apply max-w-[30rem];

    h2 {
      @apply font-medium text-base;
    }
  }
}
</style>
