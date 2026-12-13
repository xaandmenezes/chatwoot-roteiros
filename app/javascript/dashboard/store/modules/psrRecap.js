import PsrRecapAPI from 'dashboard/api/psrRecap';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';

const fetchRequest = useAbortableRequest();

const normalizeConversationId = payload => {
  if (payload && typeof payload === 'object') {
    return payload.conversationId ?? payload.conversation_id ?? null;
  }
  return payload ?? null;
};

const mergeRecap = (existing, incoming) => {
  const merged = {
    ...(existing || {}),
    ...incoming,
  };

  if (
    incoming.status === 'updating' &&
    !incoming.summary_text &&
    existing?.summary_text
  ) {
    merged.summary_text = existing.summary_text;
  }

  return merged;
};

export const state = {
  records: {},
  fetchingByConversation: {},
  refreshingByConversation: {},
};

export const getters = {
  getRecap: _state => conversationId => {
    if (conversationId === null || conversationId === undefined) return null;
    return _state.records[String(conversationId)] || null;
  },
  isFetching: _state => conversationId => {
    if (conversationId === null || conversationId === undefined) return false;
    return Boolean(_state.fetchingByConversation[String(conversationId)]);
  },
  isRefreshing: _state => conversationId => {
    if (conversationId === null || conversationId === undefined) return false;
    return Boolean(_state.refreshingByConversation[String(conversationId)]);
  },
};

export const mutations = {
  UPSERT_RECAP(_state, recap) {
    const conversationId = recap?.conversation_id;
    if (conversationId === null || conversationId === undefined) return;
    const key = String(conversationId);
    _state.records = {
      ..._state.records,
      [key]: mergeRecap(_state.records[key], recap),
    };
  },

  SET_FETCHING(_state, { conversationId, value }) {
    if (conversationId === null || conversationId === undefined) return;
    const key = String(conversationId);
    _state.fetchingByConversation = {
      ..._state.fetchingByConversation,
      [key]: Boolean(value),
    };
  },

  SET_REFRESHING(_state, { conversationId, value }) {
    if (conversationId === null || conversationId === undefined) return;
    const key = String(conversationId);
    _state.refreshingByConversation = {
      ..._state.refreshingByConversation,
      [key]: Boolean(value),
    };
  },
};

export const actions = {
  async fetch({ commit, state: _state }, payload) {
    const conversationId = normalizeConversationId(payload);
    if (conversationId === null || conversationId === '') return null;

    commit('SET_FETCHING', { conversationId, value: true });
    try {
      return await fetchRequest.run(async signal => {
        const { data } = await PsrRecapAPI.show(conversationId, { signal });
        if (signal.aborted || !data) return null;

        commit('UPSERT_RECAP', {
          ...data,
          conversation_id: data.conversation_id ?? conversationId,
        });
        return data;
      });
    } catch (error) {
      const existing = _state.records[String(conversationId)];
      if (!existing?.summary_text) {
        commit('UPSERT_RECAP', {
          conversation_id: conversationId,
          status: 'failed',
          last_error: error?.response?.data?.error || 'request_failed',
        });
      }
      throw error;
    } finally {
      commit('SET_FETCHING', { conversationId, value: false });
    }
  },

  async refresh({ commit, state: _state }, payload) {
    const conversationId = normalizeConversationId(payload);
    if (conversationId === null || conversationId === '') return null;

    commit('SET_REFRESHING', { conversationId, value: true });
    try {
      const { data } = await PsrRecapAPI.refresh(conversationId);
      if (data) {
        commit('UPSERT_RECAP', {
          ...data,
          conversation_id: data.conversation_id ?? conversationId,
        });
      }
      return data;
    } catch (error) {
      const existing = _state.records[String(conversationId)];
      commit('UPSERT_RECAP', {
        conversation_id: conversationId,
        status: existing?.summary_text ? existing.status || 'idle' : 'failed',
        last_error: error?.response?.data?.error || 'request_failed',
      });
      throw error;
    } finally {
      commit('SET_REFRESHING', { conversationId, value: false });
    }
  },

  upsert({ commit }, recap) {
    if (!recap) return;
    commit('UPSERT_RECAP', recap);
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
