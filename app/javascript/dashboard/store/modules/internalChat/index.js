import getters from './getters';
import actions from './actions';
import mutations from './mutations';

export const state = {
  categories: [],
  channels: [],
  activeChannelId: null,
  membersByChannel: {},
  messagesByChannel: {},
  hasMoreMessagesByChannel: {},
  threadsByParent: {},
  drafts: [],
  searchResults: [],
  typingByChannel: {},
  uiFlags: {
    isFetchingChannels: false,
    isFetchingMessages: false,
    isCreatingMessage: false,
    isCreatingChannel: false,
    isSearching: false,
    isFetchingDrafts: false,
    isFetchingMembers: false,
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
