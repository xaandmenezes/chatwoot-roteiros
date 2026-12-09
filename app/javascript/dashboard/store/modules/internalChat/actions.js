import InternalChatAPI from 'dashboard/api/internalChat';

const DEFAULT_PAGE_LIMIT = 50;

const extractList = (data, key) => {
  if (Array.isArray(data)) return data;
  if (Array.isArray(data?.[key])) return data[key];
  if (Array.isArray(data?.payload?.[key])) return data.payload[key];
  if (Array.isArray(data?.payload)) return data.payload;
  return [];
};

const extractRecord = (data, key) => data?.[key] || data?.payload || data;

const buildEchoId = () =>
  `ic_${Date.now()}_${Math.random().toString(36).slice(2, 10)}`;

const resolveDirectMessageName = (channel, currentUserId) => {
  if (channel.name || channel.channel_type !== 'direct_message') {
    return channel.name;
  }
  const members = Array.isArray(channel.members) ? channel.members : [];
  const otherMembers = members.filter(
    member =>
      Number(member.user_id || member.user?.id || member.id) !==
      Number(currentUserId)
  );
  const displayMembers = otherMembers.length ? otherMembers : members;
  return displayMembers
    .map(
      member => member.user?.available_name || member.user?.name || member.name
    )
    .filter(Boolean)
    .join(', ');
};

export const actions = {
  async fetchCategories({ commit }) {
    const { data } = await InternalChatAPI.getCategories();
    const categories = extractList(data, 'categories');
    commit('SET_CATEGORIES', categories);
    return categories;
  },

  async createCategory({ commit }, payload) {
    const { data } = await InternalChatAPI.createCategory(payload);
    const category = extractRecord(data, 'category');
    commit('UPSERT_CATEGORY', category);
    return category;
  },

  async updateCategory({ commit }, { id, ...payload }) {
    const { data } = await InternalChatAPI.updateCategory(id, payload);
    const category = extractRecord(data, 'category');
    commit('UPSERT_CATEGORY', category);
    return category;
  },

  async deleteCategory({ commit }, id) {
    await InternalChatAPI.deleteCategory(id);
    commit('REMOVE_CATEGORY', id);
  },

  async fetchChannels({ commit }, params = {}) {
    commit('SET_UI_FLAG', { isFetchingChannels: true });
    try {
      const { data } = await InternalChatAPI.getChannels(params);
      const channels = extractList(data, 'channels');
      commit('SET_CHANNELS', channels);
      return channels;
    } finally {
      commit('SET_UI_FLAG', { isFetchingChannels: false });
    }
  },

  async fetchChannel({ commit }, channelId) {
    const { data } = await InternalChatAPI.getChannel(channelId);
    const channel = extractRecord(data, 'channel');
    commit('UPSERT_CHANNEL', channel);
    return channel;
  },

  async createChannel({ commit }, channelPayload) {
    commit('SET_UI_FLAG', { isCreatingChannel: true });
    try {
      const { data } = await InternalChatAPI.createChannel(channelPayload);
      const channel = extractRecord(data, 'channel');
      commit('UPSERT_CHANNEL', channel);
      return channel;
    } finally {
      commit('SET_UI_FLAG', { isCreatingChannel: false });
    }
  },

  async updateChannel({ commit }, { id, ...payload }) {
    const { data } = await InternalChatAPI.updateChannel(id, payload);
    const channel = extractRecord(data, 'channel');
    commit('UPSERT_CHANNEL', channel);
    return channel;
  },

  async deleteChannel({ commit }, channelId) {
    await InternalChatAPI.deleteChannel(channelId);
    commit('REMOVE_CHANNEL', channelId);
  },

  async createDM({ commit }, userIds) {
    commit('SET_UI_FLAG', { isCreatingChannel: true });
    try {
      const { data } = await InternalChatAPI.createDM(userIds);
      const channel = extractRecord(data, 'channel');
      commit('UPSERT_CHANNEL', channel);
      return channel;
    } finally {
      commit('SET_UI_FLAG', { isCreatingChannel: false });
    }
  },

  async joinChannel({ commit }, channelId) {
    const { data } = await InternalChatAPI.joinChannel(channelId);
    const channel = extractRecord(data, 'channel');
    if (channel?.id) {
      commit('UPSERT_CHANNEL', { ...channel, is_member: true });
    }
    return channel;
  },

  async leaveChannel({ commit, state }, channelId) {
    await InternalChatAPI.leaveChannel(channelId);
    const channel = state.channels.find(
      item => Number(item.id) === Number(channelId)
    );
    if (channel && channel.channel_type === 'public_channel') {
      commit('UPSERT_CHANNEL', { ...channel, is_member: false });
    } else {
      commit('REMOVE_CHANNEL', channelId);
    }
  },

  async markChannelRead({ commit }, channelId) {
    commit('SET_CHANNEL_UNREAD_COUNT', { channelId, unreadCount: 0 });
    await InternalChatAPI.markRead(channelId);
  },

  async updateChannelPreferences({ commit }, { channelId, ...preferences }) {
    const { data } = await InternalChatAPI.updatePreferences(
      channelId,
      preferences
    );
    const channel = extractRecord(data, 'channel');
    if (channel?.id) {
      commit('UPSERT_CHANNEL', channel);
    } else {
      commit('UPSERT_CHANNEL', { id: channelId, ...preferences });
    }
    return channel;
  },

  setActiveChannel({ commit }, channelId) {
    commit('SET_ACTIVE_CHANNEL_ID', channelId);
  },

  async sendTyping(_, { channelId, typing }) {
    await InternalChatAPI.sendTyping(channelId, typing);
  },

  async fetchMembers({ commit }, channelId) {
    commit('SET_UI_FLAG', { isFetchingMembers: true });
    try {
      const { data } = await InternalChatAPI.getMembers(channelId);
      const members = extractList(data, 'members');
      commit('SET_CHANNEL_MEMBERS', { channelId, members });
      return members;
    } finally {
      commit('SET_UI_FLAG', { isFetchingMembers: false });
    }
  },

  async addMembers({ commit }, { channelId, userIds }) {
    const { data } = await InternalChatAPI.addMembers(channelId, userIds);
    const members = extractList(data, 'members');
    if (members.length) {
      commit('SET_CHANNEL_MEMBERS', { channelId, members });
    }
    return members;
  },

  async removeMember({ commit }, { channelId, userId }) {
    await InternalChatAPI.removeMember(channelId, userId);
    commit('REMOVE_CHANNEL_MEMBER', { channelId, userId });
  },

  async fetchMessages(
    { commit },
    { channelId, beforeId = null, limit = DEFAULT_PAGE_LIMIT }
  ) {
    commit('SET_UI_FLAG', { isFetchingMessages: true });
    try {
      const params = { limit };
      if (beforeId) params.before_id = beforeId;
      const { data } = await InternalChatAPI.getMessages(channelId, params);
      const messages = extractList(data, 'messages');
      const hasMore =
        typeof data?.has_more === 'boolean'
          ? data.has_more
          : messages.length >= limit;
      commit('SET_MESSAGES', {
        channelId,
        messages,
        prepend: Boolean(beforeId),
        hasMore,
      });
      return messages;
    } finally {
      commit('SET_UI_FLAG', { isFetchingMessages: false });
    }
  },

  async fetchThreadReplies({ commit }, { channelId, parentId }) {
    const { data } = await InternalChatAPI.getMessages(channelId, {
      parent_id: parentId,
    });
    const replies = extractList(data, 'messages');
    commit('SET_THREAD_REPLIES', { parentId, replies });
    return replies;
  },

  async sendMessage(
    { commit, rootGetters },
    { channelId, content = '', parentId = null, attachments = [], poll = null }
  ) {
    const echoId = buildEchoId();
    const currentUser = rootGetters.getCurrentUser;
    const optimisticMessage = {
      id: echoId,
      echo_id: echoId,
      channel_id: Number(channelId),
      parent_id: parentId,
      content,
      sender: currentUser
        ? {
            id: currentUser.id,
            name: currentUser.available_name || currentUser.name,
            avatar_url: currentUser.avatar_url,
          }
        : null,
      sender_id: currentUser?.id,
      attachments: [],
      reactions: [],
      conversation_mentions: [],
      poll: poll || null,
      replies_count: 0,
      created_at: new Date().toISOString(),
      status: 'sending',
    };

    commit('UPSERT_MESSAGE', { channelId, message: optimisticMessage });
    commit('SET_UI_FLAG', { isCreatingMessage: true });

    try {
      const { data } = await InternalChatAPI.createMessage(channelId, {
        content,
        parentId,
        echoId,
        attachments,
        poll,
      });
      const created = extractRecord(data, 'message');
      commit('UPSERT_MESSAGE', {
        channelId,
        message: {
          ...created,
          echo_id: created.echo_id || echoId,
          status: 'sent',
        },
      });
      return created;
    } catch (error) {
      commit('UPSERT_MESSAGE', {
        channelId,
        message: { ...optimisticMessage, status: 'failed' },
      });
      throw error;
    } finally {
      commit('SET_UI_FLAG', { isCreatingMessage: false });
    }
  },

  async editMessage({ commit }, { channelId, messageId, content }) {
    const { data } = await InternalChatAPI.updateMessage(channelId, messageId, {
      content,
    });
    const updated = extractRecord(data, 'message');
    commit('UPSERT_MESSAGE', { channelId, message: updated });
    return updated;
  },

  async deleteMessage({ commit }, { channelId, messageId, parentId = null }) {
    await InternalChatAPI.deleteMessage(channelId, messageId);
    commit('REMOVE_MESSAGE', { channelId, messageId, parentId });
  },

  async addReaction({ commit }, { channelId, messageId, emoji }) {
    const { data } = await InternalChatAPI.addReaction(
      channelId,
      messageId,
      emoji
    );
    const reactions = extractList(data, 'reactions');
    commit('UPDATE_MESSAGE_REACTIONS', { channelId, messageId, reactions });
    return reactions;
  },

  async removeReaction({ commit }, { channelId, messageId, emoji }) {
    const { data } = await InternalChatAPI.removeReaction(
      channelId,
      messageId,
      emoji
    );
    const reactions = extractList(data, 'reactions');
    commit('UPDATE_MESSAGE_REACTIONS', { channelId, messageId, reactions });
    return reactions;
  },

  async votePoll({ commit }, { channelId, messageId, pollId, optionIds }) {
    const { data } = await InternalChatAPI.votePoll(pollId, optionIds);
    const poll = extractRecord(data, 'poll');
    commit('UPDATE_POLL', { channelId, messageId, poll });
    return poll;
  },

  async withdrawVote(
    { commit },
    { channelId, messageId, pollId, optionId = null }
  ) {
    const { data } = await InternalChatAPI.withdrawVote(pollId, optionId);
    const poll = extractRecord(data, 'poll');
    commit('UPDATE_POLL', { channelId, messageId, poll });
    return poll;
  },

  async fetchDrafts({ commit }) {
    commit('SET_UI_FLAG', { isFetchingDrafts: true });
    try {
      const { data } = await InternalChatAPI.getDrafts();
      const drafts = extractList(data, 'drafts');
      commit('SET_DRAFTS', drafts);
      return drafts;
    } finally {
      commit('SET_UI_FLAG', { isFetchingDrafts: false });
    }
  },

  async saveDraft({ commit }, { channelId, content, parentId = null }) {
    const { data } = await InternalChatAPI.saveDraft(channelId, {
      content,
      parentId,
    });
    const draft = extractRecord(data, 'draft');
    commit('UPSERT_DRAFT', {
      channel_id: Number(channelId),
      parent_id: parentId,
      content,
      ...draft,
    });
    return draft;
  },

  async deleteDraft({ commit }, { channelId, parentId = null }) {
    await InternalChatAPI.deleteDraft(channelId, { parentId });
    commit('REMOVE_DRAFT', { channelId, parentId });
  },

  async searchMessages({ commit }, { q, channelId = null }) {
    if (!q?.trim()) {
      commit('SET_SEARCH_RESULTS', []);
      return [];
    }
    commit('SET_UI_FLAG', { isSearching: true });
    try {
      const { data } = await InternalChatAPI.search({ q, channelId });
      const results = extractList(data, 'messages');
      commit('SET_SEARCH_RESULTS', results);
      return results;
    } finally {
      commit('SET_UI_FLAG', { isSearching: false });
    }
  },

  clearSearchResults({ commit }) {
    commit('SET_SEARCH_RESULTS', []);
  },

  onMessageCreated({ commit, state, rootGetters }, data) {
    const message = data?.message || data;
    const channelId = Number(message?.channel_id || data?.channel_id);
    if (!channelId || !message) return;

    commit('UPSERT_MESSAGE', { channelId, message });

    const currentUserId = Number(rootGetters.getCurrentUserID);
    const senderId = Number(message.sender_id || message.sender?.id);
    const isActiveChannel = Number(state.activeChannelId) === channelId;
    if (!isActiveChannel && senderId !== currentUserId) {
      commit('INCREMENT_CHANNEL_UNREAD_COUNT', channelId);
    }
  },

  onMessageUpdated({ commit }, data) {
    const message = data?.message || data;
    const channelId = Number(message?.channel_id || data?.channel_id);
    if (!channelId || !message) return;
    commit('UPSERT_MESSAGE', { channelId, message });
  },

  onMessageDeleted({ commit }, data) {
    const channelId = Number(data?.channel_id);
    const messageId = Number(data?.message_id || data?.id);
    const parentId = data?.parent_id ? Number(data.parent_id) : null;
    if (!channelId || !messageId) return;
    commit('REMOVE_MESSAGE', { channelId, messageId, parentId });
  },

  onReactionUpdated({ commit }, data) {
    const channelId = Number(data?.channel_id);
    const messageId = Number(data?.message_id);
    const reactions = data?.reactions || [];
    if (!channelId || !messageId) return;
    commit('UPDATE_MESSAGE_REACTIONS', { channelId, messageId, reactions });
  },

  onPollUpdated({ commit }, data) {
    const channelId = data?.channel_id ? Number(data.channel_id) : null;
    const messageId = data?.message_id ? Number(data.message_id) : null;
    const poll = data?.poll || data;
    if (!poll) return;
    commit('UPDATE_POLL', { channelId, messageId, poll });
  },

  onChannelCreated({ commit, rootGetters }, data) {
    const channel = data?.channel || data;
    if (!channel?.id) return;
    const name = resolveDirectMessageName(
      channel,
      rootGetters.getCurrentUserID
    );
    commit('UPSERT_CHANNEL', { ...channel, name });
  },

  onChannelUpdated({ commit, state, rootGetters }, data) {
    const channel = data?.channel || data;
    if (!channel?.id) return;
    const existing = state.channels.find(
      item => Number(item.id) === Number(channel.id)
    );
    const name = resolveDirectMessageName(
      { ...existing, ...channel, name: channel.name || existing?.name },
      rootGetters.getCurrentUserID
    );
    commit('UPSERT_CHANNEL', { ...channel, name });
  },

  onChannelDeleted({ commit }, data) {
    const channelId = Number(data?.channel_id || data?.id);
    if (!channelId) return;
    commit('REMOVE_CHANNEL', channelId);
  },

  onMemberAdded({ commit }, data) {
    const channelId = Number(data?.channel_id);
    const member = data?.member || data?.user;
    if (!channelId || !member) return;
    commit('ADD_CHANNEL_MEMBER', { channelId, member });
  },

  onMemberRemoved({ commit, state, rootGetters }, data) {
    const channelId = Number(data?.channel_id);
    const userId = Number(data?.user_id);
    if (!channelId || !userId) return;

    commit('REMOVE_CHANNEL_MEMBER', { channelId, userId });

    const currentUserId = Number(rootGetters.getCurrentUserID);
    if (userId === currentUserId) {
      const channel = state.channels.find(
        item => Number(item.id) === channelId
      );
      if (channel && channel.channel_type !== 'public_channel') {
        commit('REMOVE_CHANNEL', channelId);
      } else if (channel) {
        commit('UPSERT_CHANNEL', { ...channel, is_member: false });
      }
    }
  },

  onTyping({ commit, rootGetters }, data) {
    const channelId = Number(data?.channel_id);
    const user = data?.user;
    const typing = Boolean(data?.typing ?? data?.is_typing);
    if (!channelId || !user) return;
    if (Number(user.id) === Number(rootGetters.getCurrentUserID)) return;
    commit('SET_TYPING_USER', { channelId, user, typing });
  },
};

export default actions;
