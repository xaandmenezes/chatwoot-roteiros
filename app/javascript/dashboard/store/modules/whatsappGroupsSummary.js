import ConversationAPI from '../../api/conversations';
import types from '../mutation-types';

const normalizeCount = count => {
  const parsedCount = Number(count);
  return Number.isFinite(parsedCount) && parsedCount > 0 ? parsedCount : 0;
};

export const state = {
  unreadGroupsCount: 0,
  latestGroup: null,
  hasFetched: false,
};

export const getters = {
  getUnreadGroupsCount($state) {
    return $state.unreadGroupsCount;
  },
  getLatestGroup($state) {
    return $state.latestGroup;
  },
  getHasFetched($state) {
    return $state.hasFetched;
  },
};

let latestRequest = 0;

export const actions = {
  get: async function getWhatsAppGroupsSummary({ commit }) {
    latestRequest += 1;
    const request = latestRequest;
    const accountUrl = ConversationAPI.url;
    try {
      const response = await ConversationAPI.getWhatsAppGroupsSummary();
      if (request === latestRequest && accountUrl === ConversationAPI.url) {
        commit(types.SET_WHATSAPP_GROUPS_SUMMARY, response.data.payload);
      }
    } catch (error) {
      // Ignore errors so the chat list continues rendering without blocking.
    }
  },
  clear({ commit }) {
    latestRequest += 1;
    commit(types.CLEAR_WHATSAPP_GROUPS_SUMMARY);
  },
};

export const mutations = {
  [types.SET_WHATSAPP_GROUPS_SUMMARY]($state, payload = {}) {
    $state.unreadGroupsCount = normalizeCount(payload.unread_groups_count);
    $state.latestGroup = payload.latest_group || null;
    $state.hasFetched = true;
  },
  [types.CLEAR_WHATSAPP_GROUPS_SUMMARY]($state) {
    $state.unreadGroupsCount = 0;
    $state.latestGroup = null;
    $state.hasFetched = false;
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
