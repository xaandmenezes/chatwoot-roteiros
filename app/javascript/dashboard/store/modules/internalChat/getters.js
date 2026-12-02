export const getters = {
  getCategories: state => state.categories,

  getChannels: state => state.channels.filter(channel => !channel.hidden),

  getPublicChannels: state =>
    state.channels.filter(
      channel => channel.channel_type === 'public_channel' && !channel.hidden
    ),

  getPrivateChannels: state =>
    state.channels.filter(
      channel => channel.channel_type === 'private_channel' && !channel.hidden
    ),

  getDirectMessages: state =>
    state.channels.filter(
      channel => channel.channel_type === 'direct_message' && !channel.hidden
    ),

  getFavoriteChannels: state =>
    state.channels.filter(channel => channel.favorited && !channel.hidden),

  getActiveChannel: state =>
    state.channels.find(
      channel => Number(channel.id) === Number(state.activeChannelId)
    ) || null,

  getChannelById: state => channelId =>
    state.channels.find(channel => Number(channel.id) === Number(channelId)) ||
    null,

  getMembersByChannel: state => channelId =>
    state.membersByChannel[channelId] || [],

  getMessagesByChannel: state => channelId =>
    state.messagesByChannel[channelId] || [],

  getHasMoreMessages: state => channelId =>
    Boolean(state.hasMoreMessagesByChannel[channelId]),

  getThreadReplies: state => parentId => state.threadsByParent[parentId] || [],

  getDrafts: state => state.drafts,

  getDraftForChannel:
    state =>
    (channelId, parentId = null) =>
      state.drafts.find(
        draft =>
          Number(draft.channel_id) === Number(channelId) &&
          Number(draft.parent_id || 0) === Number(parentId || 0)
      ) || null,

  getTotalUnreadCount: state =>
    state.channels.reduce((total, channel) => {
      if (channel.muted || channel.hidden) return total;
      return total + Number(channel.unread_count || 0);
    }, 0),

  getTypingUsers: state => channelId => state.typingByChannel[channelId] || [],

  getSearchResults: state => state.searchResults,

  getUIFlags: state => state.uiFlags,
};

export default getters;
