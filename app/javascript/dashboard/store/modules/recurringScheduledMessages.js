import RecurringScheduledMessagesAPI from 'dashboard/api/recurringScheduledMessages';
import {
  upsertScheduledRecord,
  removeScheduledRecord,
} from 'dashboard/helper/scheduledMessages';

export const SET_UI_FLAG = 'SET_UI_FLAG';
export const SET_RECORDS = 'SET_RECORDS';
export const SET_META = 'SET_META';
export const UPSERT_RECORD = 'UPSERT_RECORD';
export const DELETE_RECORD = 'DELETE_RECORD';

const extractConversationId = input =>
  typeof input === 'object' && input !== null ? input.conversationId : input;

const extractRecord = data =>
  data?.recurring_scheduled_message || data?.payload || data;

const syncChildScheduledMessages = ({ dispatch, rootState }, record) => {
  if (!rootState?.scheduledMessages || !record) return;

  if (record.pending_scheduled_message?.id) {
    dispatch(
      'scheduledMessages/onScheduledMessageUpdated',
      record.pending_scheduled_message,
      { root: true }
    );
  }

  if (Array.isArray(record.scheduled_messages)) {
    record.scheduled_messages.forEach(item => {
      if (item?.id) {
        dispatch('scheduledMessages/onScheduledMessageUpdated', item, {
          root: true,
        });
      }
    });
  }
};

export const state = {
  records: {},
  metaByConversation: {},
  uiFlags: {
    isFetching: false,
    isCreating: false,
    isUpdating: false,
    isDeleting: false,
  },
};

export const getters = {
  getRecurringScheduledMessages: $state => conversationId => {
    const records = $state.records[conversationId] || [];
    const statusPriority = { active: 0, draft: 1, completed: 2, cancelled: 3 };
    return [...records].sort((a, b) => {
      const priorityDiff =
        (statusPriority[a.status] ?? 4) - (statusPriority[b.status] ?? 4);
      if (priorityDiff !== 0) return priorityDiff;
      return Number(b.id) - Number(a.id);
    });
  },
  getMetaByConversation: $state => conversationId =>
    $state.metaByConversation[conversationId] || {},
  getPendingCount: $state => conversationId => {
    const records = $state.records[conversationId] || [];
    return records.filter(item => ['active', 'pending'].includes(item.status))
      .length;
  },
  getUIFlags: $state => $state.uiFlags,
};

export const actions = {
  async get({ commit }, input) {
    const conversationId = extractConversationId(input);
    commit(SET_UI_FLAG, { isFetching: true });
    try {
      const { data } = await RecurringScheduledMessagesAPI.get(conversationId);
      const records = Array.isArray(data) ? data : data?.payload || [];
      commit(SET_RECORDS, { conversationId, records });
      if (data?.meta) {
        commit(SET_META, { conversationId, meta: data.meta });
      }
      return data;
    } finally {
      commit(SET_UI_FLAG, { isFetching: false });
    }
  },

  async create(
    { commit, dispatch, rootState },
    { conversationId, ...payload }
  ) {
    commit(SET_UI_FLAG, { isCreating: true });
    try {
      const { data } = await RecurringScheduledMessagesAPI.create(
        conversationId,
        payload
      );
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
        syncChildScheduledMessages({ dispatch, rootState }, record);
      }
      if (data?.meta) {
        commit(SET_META, { conversationId, meta: data.meta });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isCreating: false });
    }
  },

  async update(
    { commit, dispatch, rootState },
    { conversationId, id, ...payload }
  ) {
    commit(SET_UI_FLAG, { isUpdating: true });
    try {
      const { data } = await RecurringScheduledMessagesAPI.update(
        conversationId,
        id,
        payload
      );
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
        syncChildScheduledMessages({ dispatch, rootState }, record);
      }
      if (data?.meta) {
        commit(SET_META, { conversationId, meta: data.meta });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isUpdating: false });
    }
  },

  async cancel({ commit, dispatch, rootState }, { conversationId, id }) {
    commit(SET_UI_FLAG, { isUpdating: true });
    try {
      const { data } = await RecurringScheduledMessagesAPI.cancel(
        conversationId,
        id
      );
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
        syncChildScheduledMessages({ dispatch, rootState }, record);
        if (
          rootState?.scheduledMessages &&
          !Array.isArray(record.scheduled_messages)
        ) {
          dispatch('scheduledMessages/get', conversationId, { root: true });
        }
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isUpdating: false });
    }
  },

  async delete({ commit, dispatch, rootState }, { conversationId, id }) {
    commit(SET_UI_FLAG, { isDeleting: true });
    try {
      await RecurringScheduledMessagesAPI.delete(conversationId, id);
      commit(DELETE_RECORD, { conversationId, id });
      if (rootState?.scheduledMessages) {
        dispatch('scheduledMessages/get', conversationId, { root: true });
      }
    } finally {
      commit(SET_UI_FLAG, { isDeleting: false });
    }
  },

  onRecurringScheduledMessageCreated({ commit, dispatch, rootState }, data) {
    const record = extractRecord(data);
    const conversationId = record?.conversation_id || data?.conversation_id;
    if (!conversationId || !record?.id) return;
    commit(UPSERT_RECORD, { conversationId, record });
    syncChildScheduledMessages({ dispatch, rootState }, record);
  },

  onRecurringScheduledMessageUpdated({ commit, dispatch, rootState }, data) {
    const record = extractRecord(data);
    const conversationId = record?.conversation_id || data?.conversation_id;
    if (!conversationId || !record?.id) return;
    commit(UPSERT_RECORD, { conversationId, record });
    syncChildScheduledMessages({ dispatch, rootState }, record);
  },
};

export const mutations = {
  [SET_UI_FLAG]($state, flags) {
    $state.uiFlags = {
      ...$state.uiFlags,
      ...flags,
    };
  },

  [SET_RECORDS]($state, { conversationId, records }) {
    $state.records = {
      ...$state.records,
      [conversationId]: records,
    };
  },

  [SET_META]($state, { conversationId, meta }) {
    $state.metaByConversation = {
      ...$state.metaByConversation,
      [conversationId]: meta,
    };
  },

  [UPSERT_RECORD]($state, { conversationId, record }) {
    const existing = $state.records[conversationId] || [];
    $state.records = {
      ...$state.records,
      [conversationId]: upsertScheduledRecord(existing, record),
    };
  },

  [DELETE_RECORD]($state, { conversationId, id }) {
    const existing = $state.records[conversationId] || [];
    $state.records = {
      ...$state.records,
      [conversationId]: removeScheduledRecord(existing, id),
    };
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
