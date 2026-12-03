import ScheduledMessagesAPI from 'dashboard/api/scheduledMessages';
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

const extractRecord = data => data?.scheduled_message || data?.payload || data;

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
  getScheduledMessages: $state => conversationId => {
    const records = $state.records[conversationId] || [];
    return [...records].sort((a, b) => {
      const aTime = Number(a.scheduled_at ?? a.created_at ?? 0);
      const bTime = Number(b.scheduled_at ?? b.created_at ?? 0);
      return aTime - bTime || Number(a.id) - Number(b.id);
    });
  },
  getMetaByConversation: $state => conversationId =>
    $state.metaByConversation[conversationId] || {},
  getPendingCount:
    ($state, _getters, _rootState, rootGetters) => conversationId => {
      const scheduled = $state.records[conversationId] || [];
      const recurringGetter =
        rootGetters?.[
          'recurringScheduledMessages/getRecurringScheduledMessages'
        ];
      const recurring = recurringGetter
        ? recurringGetter(conversationId) || []
        : [];
      const activeRecurringIds = new Set(
        recurring
          .filter(item => ['active', 'pending'].includes(item.status))
          .map(item => Number(item.id))
      );

      const standalonePendingCount = scheduled.filter(item => {
        if (item.status !== 'pending') return false;
        if (!item.recurring_scheduled_message_id) return true;
        return !activeRecurringIds.has(
          Number(item.recurring_scheduled_message_id)
        );
      }).length;

      return standalonePendingCount + activeRecurringIds.size;
    },
  getUIFlags: $state => $state.uiFlags,
};

export const actions = {
  async get({ commit }, input) {
    const conversationId = extractConversationId(input);
    commit(SET_UI_FLAG, { isFetching: true });
    try {
      const { data } = await ScheduledMessagesAPI.get(conversationId);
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

  async create({ commit }, { conversationId, ...payload }) {
    commit(SET_UI_FLAG, { isCreating: true });
    try {
      const { data } = await ScheduledMessagesAPI.create(
        conversationId,
        payload
      );
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
      }
      if (data?.meta) {
        commit(SET_META, { conversationId, meta: data.meta });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isCreating: false });
    }
  },

  async update({ commit }, { conversationId, id, ...payload }) {
    commit(SET_UI_FLAG, { isUpdating: true });
    try {
      const { data } = await ScheduledMessagesAPI.update(
        conversationId,
        id,
        payload
      );
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
      }
      if (data?.meta) {
        commit(SET_META, { conversationId, meta: data.meta });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isUpdating: false });
    }
  },

  async cancel({ commit }, { conversationId, id }) {
    commit(SET_UI_FLAG, { isUpdating: true });
    try {
      const { data } = await ScheduledMessagesAPI.cancel(conversationId, id);
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isUpdating: false });
    }
  },

  async retry({ commit }, { conversationId, id }) {
    commit(SET_UI_FLAG, { isUpdating: true });
    try {
      const { data } = await ScheduledMessagesAPI.retry(conversationId, id);
      const record = extractRecord(data);
      if (record?.id) {
        commit(UPSERT_RECORD, { conversationId, record });
      }
      return record;
    } finally {
      commit(SET_UI_FLAG, { isUpdating: false });
    }
  },

  async delete({ commit }, { conversationId, id }) {
    commit(SET_UI_FLAG, { isDeleting: true });
    try {
      await ScheduledMessagesAPI.delete(conversationId, id);
      commit(DELETE_RECORD, { conversationId, id });
    } finally {
      commit(SET_UI_FLAG, { isDeleting: false });
    }
  },

  onScheduledMessageCreated({ commit }, data) {
    const record = extractRecord(data);
    const conversationId = record?.conversation_id || data?.conversation_id;
    if (!conversationId || !record?.id) return;
    commit(UPSERT_RECORD, { conversationId, record });
  },

  onScheduledMessageUpdated({ commit }, data) {
    const record = extractRecord(data);
    const conversationId = record?.conversation_id || data?.conversation_id;
    if (!conversationId || !record?.id) return;
    commit(UPSERT_RECORD, { conversationId, record });
  },

  onScheduledMessageDeleted({ commit }, data) {
    const conversationId = data?.conversation_id;
    const id = data?.id || data?.scheduled_message_id;
    if (!conversationId || !id) return;
    commit(DELETE_RECORD, { conversationId, id });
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
