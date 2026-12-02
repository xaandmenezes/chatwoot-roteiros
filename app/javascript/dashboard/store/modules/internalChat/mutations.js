const upsertById = (list, item) => {
  const index = list.findIndex(entry => Number(entry.id) === Number(item.id));
  if (index === -1) {
    return [...list, item];
  }
  const updated = [...list];
  updated[index] = { ...updated[index], ...item };
  return updated;
};

const upsertMessage = (list, message) => {
  const existingIndex = list.findIndex(
    item =>
      (message.id && Number(item.id) === Number(message.id)) ||
      (message.echo_id && item.echo_id === message.echo_id)
  );
  if (existingIndex === -1) {
    return [...list, message];
  }
  const updated = [...list];
  updated[existingIndex] = { ...updated[existingIndex], ...message };
  return updated;
};

const updateMessageInList = (list, messageId, updater) =>
  list.map(message =>
    Number(message.id) === Number(messageId) ? updater(message) : message
  );

export const mutations = {
  SET_UI_FLAG(state, flags) {
    state.uiFlags = { ...state.uiFlags, ...flags };
  },

  SET_CATEGORIES(state, categories) {
    state.categories = categories;
  },

  UPSERT_CATEGORY(state, category) {
    state.categories = upsertById(state.categories, category);
  },

  REMOVE_CATEGORY(state, categoryId) {
    state.categories = state.categories.filter(
      category => Number(category.id) !== Number(categoryId)
    );
  },

  SET_CHANNELS(state, channels) {
    state.channels = channels;
  },

  UPSERT_CHANNEL(state, channel) {
    state.channels = upsertById(state.channels, channel);
  },

  REMOVE_CHANNEL(state, channelId) {
    state.channels = state.channels.filter(
      channel => Number(channel.id) !== Number(channelId)
    );
    if (Number(state.activeChannelId) === Number(channelId)) {
      state.activeChannelId = null;
    }
    delete state.messagesByChannel[channelId];
    delete state.hasMoreMessagesByChannel[channelId];
    delete state.membersByChannel[channelId];
    delete state.typingByChannel[channelId];
  },

  SET_ACTIVE_CHANNEL_ID(state, channelId) {
    state.activeChannelId = channelId ? Number(channelId) : null;
  },

  SET_CHANNEL_UNREAD_COUNT(state, { channelId, unreadCount }) {
    state.channels = state.channels.map(channel =>
      Number(channel.id) === Number(channelId)
        ? { ...channel, unread_count: Math.max(0, Number(unreadCount || 0)) }
        : channel
    );
  },

  INCREMENT_CHANNEL_UNREAD_COUNT(state, channelId) {
    state.channels = state.channels.map(channel =>
      Number(channel.id) === Number(channelId)
        ? { ...channel, unread_count: Number(channel.unread_count || 0) + 1 }
        : channel
    );
  },

  SET_CHANNEL_MEMBERS(state, { channelId, members }) {
    state.membersByChannel = {
      ...state.membersByChannel,
      [channelId]: members,
    };
  },

  ADD_CHANNEL_MEMBER(state, { channelId, member }) {
    const existing = state.membersByChannel[channelId] || [];
    const nextMembers = upsertById(existing, member);
    state.membersByChannel = {
      ...state.membersByChannel,
      [channelId]: nextMembers,
    };
    state.channels = state.channels.map(channel =>
      Number(channel.id) === Number(channelId)
        ? { ...channel, member_count: nextMembers.length }
        : channel
    );
  },

  REMOVE_CHANNEL_MEMBER(state, { channelId, userId }) {
    const existing = state.membersByChannel[channelId] || [];
    const nextMembers = existing.filter(
      member => Number(member.id || member.user_id) !== Number(userId)
    );
    state.membersByChannel = {
      ...state.membersByChannel,
      [channelId]: nextMembers,
    };
    state.channels = state.channels.map(channel =>
      Number(channel.id) === Number(channelId)
        ? {
            ...channel,
            member_count: Math.max(0, Number(channel.member_count || 1) - 1),
          }
        : channel
    );
  },

  SET_MESSAGES(state, { channelId, messages, prepend = false, hasMore }) {
    const existing = state.messagesByChannel[channelId] || [];
    let merged = messages;
    if (prepend) {
      const existingIds = new Set(existing.map(m => Number(m.id)));
      const uniqueOlder = messages.filter(m => !existingIds.has(Number(m.id)));
      merged = [...uniqueOlder, ...existing];
    }
    state.messagesByChannel = {
      ...state.messagesByChannel,
      [channelId]: merged,
    };
    if (typeof hasMore === 'boolean') {
      state.hasMoreMessagesByChannel = {
        ...state.hasMoreMessagesByChannel,
        [channelId]: hasMore,
      };
    }
  },

  UPSERT_MESSAGE(state, { channelId, message }) {
    if (message.parent_id) {
      const parentId = message.parent_id;
      const existingReplies = state.threadsByParent[parentId] || [];
      const hadReply = existingReplies.some(
        item =>
          (message.id && Number(item.id) === Number(message.id)) ||
          (message.echo_id && item.echo_id === message.echo_id)
      );
      state.threadsByParent = {
        ...state.threadsByParent,
        [parentId]: upsertMessage(existingReplies, message),
      };
      if (!hadReply) {
        const channelMessages = state.messagesByChannel[channelId] || [];
        state.messagesByChannel = {
          ...state.messagesByChannel,
          [channelId]: updateMessageInList(channelMessages, parentId, msg => ({
            ...msg,
            replies_count: Number(msg.replies_count || 0) + 1,
          })),
        };
      }
      return;
    }

    const existing = state.messagesByChannel[channelId] || [];
    state.messagesByChannel = {
      ...state.messagesByChannel,
      [channelId]: upsertMessage(existing, message),
    };
  },

  REMOVE_MESSAGE(state, { channelId, messageId, parentId = null }) {
    if (parentId) {
      const replies = state.threadsByParent[parentId] || [];
      state.threadsByParent = {
        ...state.threadsByParent,
        [parentId]: replies.filter(
          reply => Number(reply.id) !== Number(messageId)
        ),
      };
      const channelMessages = state.messagesByChannel[channelId] || [];
      state.messagesByChannel = {
        ...state.messagesByChannel,
        [channelId]: updateMessageInList(channelMessages, parentId, msg => ({
          ...msg,
          replies_count: Math.max(0, Number(msg.replies_count || 1) - 1),
        })),
      };
      return;
    }

    const existing = state.messagesByChannel[channelId] || [];
    state.messagesByChannel = {
      ...state.messagesByChannel,
      [channelId]: existing.filter(
        message => Number(message.id) !== Number(messageId)
      ),
    };
  },

  SET_THREAD_REPLIES(state, { parentId, replies }) {
    state.threadsByParent = {
      ...state.threadsByParent,
      [parentId]: replies,
    };
  },

  UPDATE_MESSAGE_REACTIONS(state, { channelId, messageId, reactions }) {
    const channelMessages = state.messagesByChannel[channelId] || [];
    state.messagesByChannel = {
      ...state.messagesByChannel,
      [channelId]: updateMessageInList(channelMessages, messageId, msg => ({
        ...msg,
        reactions,
      })),
    };

    Object.keys(state.threadsByParent).forEach(parentId => {
      const replies = state.threadsByParent[parentId];
      if (replies.some(r => Number(r.id) === Number(messageId))) {
        state.threadsByParent = {
          ...state.threadsByParent,
          [parentId]: updateMessageInList(replies, messageId, msg => ({
            ...msg,
            reactions,
          })),
        };
      }
    });
  },

  UPDATE_POLL(state, { channelId, messageId, poll }) {
    const applyPoll = msg => {
      if (
        (messageId && Number(msg.id) === Number(messageId)) ||
        (poll?.id && Number(msg.poll?.id) === Number(poll.id))
      ) {
        return { ...msg, poll };
      }
      return msg;
    };

    if (channelId && state.messagesByChannel[channelId]) {
      state.messagesByChannel = {
        ...state.messagesByChannel,
        [channelId]: state.messagesByChannel[channelId].map(applyPoll),
      };
    } else {
      Object.keys(state.messagesByChannel).forEach(cid => {
        state.messagesByChannel[cid] =
          state.messagesByChannel[cid].map(applyPoll);
      });
    }

    Object.keys(state.threadsByParent).forEach(parentId => {
      state.threadsByParent[parentId] =
        state.threadsByParent[parentId].map(applyPoll);
    });
  },

  SET_DRAFTS(state, drafts) {
    state.drafts = drafts;
  },

  UPSERT_DRAFT(state, draft) {
    const index = state.drafts.findIndex(
      item =>
        Number(item.channel_id) === Number(draft.channel_id) &&
        Number(item.parent_id || 0) === Number(draft.parent_id || 0)
    );
    if (index === -1) {
      state.drafts = [draft, ...state.drafts];
    } else {
      const updated = [...state.drafts];
      updated[index] = { ...updated[index], ...draft };
      state.drafts = updated;
    }
  },

  REMOVE_DRAFT(state, { channelId, parentId = null }) {
    state.drafts = state.drafts.filter(
      item =>
        !(
          Number(item.channel_id) === Number(channelId) &&
          Number(item.parent_id || 0) === Number(parentId || 0)
        )
    );
  },

  SET_SEARCH_RESULTS(state, results) {
    state.searchResults = results;
  },

  SET_TYPING_USER(state, { channelId, user, typing }) {
    const existing = state.typingByChannel[channelId] || [];
    const userId = Number(user?.id);
    if (!userId) return;

    if (typing) {
      const alreadyTyping = existing.some(u => Number(u.id) === userId);
      if (!alreadyTyping) {
        state.typingByChannel = {
          ...state.typingByChannel,
          [channelId]: [...existing, user],
        };
      }
    } else {
      state.typingByChannel = {
        ...state.typingByChannel,
        [channelId]: existing.filter(u => Number(u.id) !== userId),
      };
    }
  },
};

export default mutations;
