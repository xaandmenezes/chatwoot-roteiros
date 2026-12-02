<script setup>
import { computed, onBeforeUnmount, onMounted, ref, watch } from 'vue';
import { useRoute, useRouter } from 'vue-router';
import { useI18n } from 'vue-i18n';
import { useStore, useMapGetter } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';
import Icon from 'dashboard/components-next/icon/Icon.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ChannelSidebar from './ChannelSidebar.vue';
import ChannelView from './ChannelView.vue';
import DraftsPanel from './DraftsPanel.vue';
import CreateChannelModal from './CreateChannelModal.vue';
import CreateDMModal from './CreateDMModal.vue';
import ChannelMembersModal from './ChannelMembersModal.vue';

const route = useRoute();
const router = useRouter();
const store = useStore();
const { t } = useI18n();

const showCreateChannelModal = ref(false);
const showCreateDMModal = ref(false);
const showMembersModal = ref(false);
const showDraftsPanel = ref(false);
const activeThreadMessage = ref(null);

const accountId = useMapGetter('getCurrentAccountId');
const currentUserId = useMapGetter('getCurrentUserID');
const agents = useMapGetter('agents/getAgents');

const categories = useMapGetter('internalChat/getCategories');
const channels = useMapGetter('internalChat/getChannels');
const publicChannels = useMapGetter('internalChat/getPublicChannels');
const privateChannels = useMapGetter('internalChat/getPrivateChannels');
const directMessages = useMapGetter('internalChat/getDirectMessages');
const favoriteChannels = useMapGetter('internalChat/getFavoriteChannels');
const activeChannel = useMapGetter('internalChat/getActiveChannel');
const getMessagesByChannel = useMapGetter('internalChat/getMessagesByChannel');
const getHasMoreMessages = useMapGetter('internalChat/getHasMoreMessages');
const getMembersByChannel = useMapGetter('internalChat/getMembersByChannel');
const getThreadReplies = useMapGetter('internalChat/getThreadReplies');
const getTypingUsers = useMapGetter('internalChat/getTypingUsers');
const drafts = useMapGetter('internalChat/getDrafts');
const getDraftForChannel = useMapGetter('internalChat/getDraftForChannel');
const searchResults = useMapGetter('internalChat/getSearchResults');
const uiFlags = useMapGetter('internalChat/getUIFlags');

const routeChannelId = computed(() =>
  route.params.channelId ? Number(route.params.channelId) : null
);

const activeMessages = computed(() =>
  activeChannel.value ? getMessagesByChannel.value(activeChannel.value.id) : []
);

const hasMoreMessages = computed(() =>
  activeChannel.value ? getHasMoreMessages.value(activeChannel.value.id) : false
);

const activeMembers = computed(() =>
  activeChannel.value ? getMembersByChannel.value(activeChannel.value.id) : []
);

const activeTypingUsers = computed(() =>
  activeChannel.value ? getTypingUsers.value(activeChannel.value.id) : []
);

const activeChannelDraft = computed(() =>
  activeChannel.value
    ? getDraftForChannel.value(activeChannel.value.id, null)?.content || ''
    : ''
);

const activeThreadReplies = computed(() =>
  activeThreadMessage.value
    ? getThreadReplies.value(activeThreadMessage.value.id)
    : []
);

const activeThreadDraft = computed(() =>
  activeChannel.value && activeThreadMessage.value
    ? getDraftForChannel.value(
        activeChannel.value.id,
        activeThreadMessage.value.id
      )?.content || ''
    : ''
);

const openChannelById = async channelId => {
  showDraftsPanel.value = false;
  activeThreadMessage.value = null;
  if (Number(route.params.channelId) !== Number(channelId)) {
    router.push({
      name: 'internal_chat_channel',
      params: { accountId: accountId.value, channelId },
    });
  }
};

const loadChannelData = async channelId => {
  if (!channelId) {
    store.dispatch('internalChat/setActiveChannel', null);
    return;
  }
  store.dispatch('internalChat/setActiveChannel', channelId);
  try {
    await store.dispatch('internalChat/fetchMessages', { channelId });
    store.dispatch('internalChat/markChannelRead', channelId).catch(() => {});
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.LOAD_MESSAGES'));
  }
};

watch(
  routeChannelId,
  channelId => {
    activeThreadMessage.value = null;
    loadChannelData(channelId);
  },
  { immediate: true }
);

onMounted(async () => {
  await Promise.allSettled([
    store.dispatch('internalChat/fetchChannels'),
    store.dispatch('internalChat/fetchCategories'),
    store.dispatch('internalChat/fetchDrafts'),
    store.dispatch('agents/get'),
  ]);

  if (!routeChannelId.value && channels.value.length) {
    openChannelById(channels.value[0].id);
  }
});

onBeforeUnmount(() => {
  store.dispatch('internalChat/setActiveChannel', null);
});

const handleCreateChannel = async payload => {
  try {
    const channel = await store.dispatch('internalChat/createChannel', payload);
    showCreateChannelModal.value = false;
    if (channel?.id) openChannelById(channel.id);
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.CREATE_CHANNEL'));
  }
};

const handleCreateDM = async userIds => {
  try {
    const channel = await store.dispatch('internalChat/createDM', userIds);
    showCreateDMModal.value = false;
    if (channel?.id) openChannelById(channel.id);
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.CREATE_DM'));
  }
};

const handleCreateCategory = async name => {
  try {
    await store.dispatch('internalChat/createCategory', { name });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.CREATE_CATEGORY'));
  }
};

const handleSearch = query => {
  if (!query.trim()) {
    store.dispatch('internalChat/clearSearchResults');
    return;
  }
  store.dispatch('internalChat/searchMessages', { q: query });
};

const handleLoadMore = () => {
  if (!activeChannel.value || !activeMessages.value.length) return;
  const oldestId = activeMessages.value[0]?.id;
  if (!oldestId) return;
  store.dispatch('internalChat/fetchMessages', {
    channelId: activeChannel.value.id,
    beforeId: oldestId,
  });
};

const handleSendMessage = async payload => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/sendMessage', {
      channelId: activeChannel.value.id,
      ...payload,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.SEND_MESSAGE'));
  }
};

const handleEditMessage = async ({ messageId, content }) => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/editMessage', {
      channelId: activeChannel.value.id,
      messageId,
      content,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.EDIT_MESSAGE'));
  }
};

const handleDeleteMessage = async ({ messageId, parentId }) => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/deleteMessage', {
      channelId: activeChannel.value.id,
      messageId,
      parentId,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.DELETE_MESSAGE'));
  }
};

const handleToggleReaction = async ({ messageId, emoji, reactedByMe }) => {
  if (!activeChannel.value) return;
  const action = reactedByMe
    ? 'internalChat/removeReaction'
    : 'internalChat/addReaction';
  try {
    await store.dispatch(action, {
      channelId: activeChannel.value.id,
      messageId,
      emoji,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.REACTION'));
  }
};

const handleVotePoll = async ({ pollId, optionIds, messageId }) => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/votePoll', {
      channelId: activeChannel.value.id,
      messageId,
      pollId,
      optionIds,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.POLL_VOTE'));
  }
};

const handleWithdrawVote = async ({ pollId, optionId, messageId }) => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/withdrawVote', {
      channelId: activeChannel.value.id,
      messageId,
      pollId,
      optionId,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.POLL_WITHDRAW'));
  }
};

const handleSaveDraft = ({ content, parentId }) => {
  if (!activeChannel.value) return;
  store
    .dispatch('internalChat/saveDraft', {
      channelId: activeChannel.value.id,
      content,
      parentId,
    })
    .catch(() => {});
};

const handleDeleteDraft = ({ channelId, parentId }) => {
  const targetChannelId = channelId || activeChannel.value?.id;
  if (!targetChannelId) return;
  store
    .dispatch('internalChat/deleteDraft', {
      channelId: targetChannelId,
      parentId,
    })
    .catch(() => {});
};

const handleTyping = typing => {
  if (!activeChannel.value) return;
  store
    .dispatch('internalChat/sendTyping', {
      channelId: activeChannel.value.id,
      typing,
    })
    .catch(() => {});
};

const handleOpenMembers = () => {
  if (!activeChannel.value) return;
  showMembersModal.value = true;
  store.dispatch('internalChat/fetchMembers', activeChannel.value.id);
};

const handleAddMembers = async userIds => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/addMembers', {
      channelId: activeChannel.value.id,
      userIds,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.UPDATE_MEMBERS'));
  }
};

const handleRemoveMember = async userId => {
  if (!activeChannel.value) return;
  try {
    await store.dispatch('internalChat/removeMember', {
      channelId: activeChannel.value.id,
      userId,
    });
  } catch {
    useAlert(t('INTERNAL_CHAT.ERRORS.UPDATE_MEMBERS'));
  }
};

const handleToggleFavorite = () => {
  if (!activeChannel.value) return;
  store.dispatch('internalChat/updateChannelPreferences', {
    channelId: activeChannel.value.id,
    favorited: !activeChannel.value.favorited,
  });
};

const handleToggleMute = () => {
  if (!activeChannel.value) return;
  store.dispatch('internalChat/updateChannelPreferences', {
    channelId: activeChannel.value.id,
    muted: !activeChannel.value.muted,
  });
};

const handleJoinChannel = () => {
  if (!activeChannel.value) return;
  store.dispatch('internalChat/joinChannel', activeChannel.value.id);
};

const handleLeaveChannel = async () => {
  if (!activeChannel.value) return;
  await store.dispatch('internalChat/leaveChannel', activeChannel.value.id);
  router.push({
    name: 'internal_chat_index',
    params: { accountId: accountId.value },
  });
};

const handleOpenThread = message => {
  activeThreadMessage.value = message;
  if (activeChannel.value) {
    store.dispatch('internalChat/fetchThreadReplies', {
      channelId: activeChannel.value.id,
      parentId: message.id,
    });
  }
};
</script>

<template>
  <main
    class="flex flex-1 w-full h-full min-w-0 min-h-0 overflow-hidden bg-n-surface-1"
  >
    <ChannelSidebar
      :public-channels="publicChannels"
      :private-channels="privateChannels"
      :direct-messages="directMessages"
      :favorite-channels="favoriteChannels"
      :active-channel-id="activeChannel?.id"
      :drafts-count="drafts.length"
      :show-drafts="showDraftsPanel"
      :search-results="searchResults"
      :is-searching="uiFlags.isSearching"
      @select-channel="openChannelById"
      @open-create-channel="showCreateChannelModal = true"
      @open-create-d-m="showCreateDMModal = true"
      @create-category="handleCreateCategory"
      @toggle-drafts="showDraftsPanel = !showDraftsPanel"
      @search="handleSearch"
    />

    <DraftsPanel
      v-if="showDraftsPanel"
      :drafts="drafts"
      :channels="channels"
      @open-channel="openChannelById"
      @discard-draft="handleDeleteDraft"
      @close="showDraftsPanel = false"
    />

    <ChannelView
      v-else-if="activeChannel"
      :channel="activeChannel"
      :messages="activeMessages"
      :has-more-messages="hasMoreMessages"
      :is-fetching-messages="uiFlags.isFetchingMessages"
      :is-sending-message="uiFlags.isCreatingMessage"
      :typing-users="activeTypingUsers"
      :agents="agents"
      :current-user-id="currentUserId"
      :account-id="accountId"
      :channel-draft="activeChannelDraft"
      :active-thread-message="activeThreadMessage"
      :thread-replies="activeThreadReplies"
      :thread-draft="activeThreadDraft"
      @load-more="handleLoadMore"
      @send="handleSendMessage"
      @edit-message="handleEditMessage"
      @delete-message="handleDeleteMessage"
      @toggle-reaction="handleToggleReaction"
      @vote-poll="handleVotePoll"
      @withdraw-vote="handleWithdrawVote"
      @save-draft="handleSaveDraft"
      @delete-draft="handleDeleteDraft"
      @typing="handleTyping"
      @open-members="handleOpenMembers"
      @toggle-favorite="handleToggleFavorite"
      @toggle-mute="handleToggleMute"
      @join-channel="handleJoinChannel"
      @leave-channel="handleLeaveChannel"
      @open-thread="handleOpenThread"
      @close-thread="activeThreadMessage = null"
    />

    <section
      v-else
      class="flex flex-col items-center justify-center flex-1 h-full p-6 text-center gap-3 text-n-slate-10"
    >
      <Icon icon="i-lucide-messages-square" class="size-10 text-n-slate-9" />
      <h2 class="text-base font-semibold text-n-slate-12">
        {{ t('INTERNAL_CHAT.EMPTY_STATE.TITLE') }}
      </h2>
      <p class="text-sm max-w-sm">
        {{ t('INTERNAL_CHAT.EMPTY_STATE.DESCRIPTION') }}
      </p>
      <Button
        size="sm"
        icon="i-lucide-plus"
        :label="t('INTERNAL_CHAT.CHANNELS.CREATE_BUTTON')"
        @click="showCreateChannelModal = true"
      />
    </section>

    <CreateChannelModal
      :show="showCreateChannelModal"
      :categories="categories"
      :agents="agents"
      :is-creating="uiFlags.isCreatingChannel"
      @close="showCreateChannelModal = false"
      @create="handleCreateChannel"
    />

    <CreateDMModal
      :show="showCreateDMModal"
      :agents="agents"
      :current-user-id="currentUserId"
      :is-creating="uiFlags.isCreatingChannel"
      @close="showCreateDMModal = false"
      @create="handleCreateDM"
    />

    <ChannelMembersModal
      :show="showMembersModal"
      :channel="activeChannel"
      :members="activeMembers"
      :agents="agents"
      :current-user-id="currentUserId"
      :is-fetching="uiFlags.isFetchingMembers"
      @close="showMembersModal = false"
      @add-members="handleAddMembers"
      @remove-member="handleRemoveMember"
    />
  </main>
</template>
