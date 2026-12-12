import PsrSalesTasksAPI from 'dashboard/api/psrSalesTasks';

const emptyCounts = () => ({
  overdue: 0,
  today: 0,
  upcoming: 0,
  completed: 0,
});

const recomputeCounts = (tasks = []) => {
  const counts = emptyCounts();
  tasks.forEach(task => {
    const bucket = task.bucket;
    if (bucket && Object.hasOwn(counts, bucket)) {
      counts[bucket] += 1;
    }
  });
  return counts;
};

const sortByDue = tasks =>
  [...tasks].sort((a, b) => new Date(a.due_at) - new Date(b.due_at));

const upsertInList = (list, task) => {
  const exists = list.some(item => item.id === task.id);
  const next = exists
    ? list.map(item => (item.id === task.id ? task : item))
    : [...list, task];
  return sortByDue(next);
};

export const state = {
  tasks: [],
  counts: emptyCounts(),
  conversationTasks: {},
  conversationCounts: {},
  uiFlags: {
    isFetching: false,
    isFetchingConversation: false,
    isCreating: false,
    isUpdating: false,
    isDeleting: false,
  },
};

export const getters = {
  getTasks: _state => _state.tasks,
  getCounts: _state => _state.counts,
  getOverdueCount: _state => _state.counts?.overdue || 0,
  getTasksByBucket: _state => bucket =>
    _state.tasks.filter(task => task.bucket === bucket),
  getConversationTasks: _state => conversationId =>
    _state.conversationTasks[conversationId] || [],
  getConversationCounts: _state => conversationId =>
    _state.conversationCounts[conversationId] || emptyCounts(),
  getUIFlags: _state => _state.uiFlags,
};

export const actions = {
  async fetchTasks({ commit }, params = {}) {
    commit('SET_UI_FLAG', { isFetching: true });
    try {
      const { data } = await PsrSalesTasksAPI.getTasks(params);
      commit('SET_TASKS', {
        tasks: data?.payload || [],
        counts: data?.meta?.counts,
      });
      return data;
    } finally {
      commit('SET_UI_FLAG', { isFetching: false });
    }
  },

  async fetchConversationTasks({ commit }, { conversationId, params = {} }) {
    commit('SET_UI_FLAG', { isFetchingConversation: true });
    try {
      const { data } = await PsrSalesTasksAPI.getConversationTasks(
        conversationId,
        params
      );
      commit('SET_CONVERSATION_TASKS', {
        conversationId,
        tasks: data?.payload || [],
        counts: data?.meta?.counts,
      });
      return data;
    } finally {
      commit('SET_UI_FLAG', { isFetchingConversation: false });
    }
  },

  async createTask({ commit }, taskData) {
    commit('SET_UI_FLAG', { isCreating: true });
    try {
      const { data } = await PsrSalesTasksAPI.createTask(taskData);
      commit('UPSERT_TASK', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isCreating: false });
    }
  },

  async updateTask({ commit }, { id, ...taskData }) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.updateTask(id, taskData);
      commit('UPSERT_TASK', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },

  async deleteTask({ commit }, id) {
    commit('SET_UI_FLAG', { isDeleting: true });
    try {
      await PsrSalesTasksAPI.deleteTask(id);
      commit('REMOVE_TASK', { id });
    } finally {
      commit('SET_UI_FLAG', { isDeleting: false });
    }
  },

  async completeTask({ commit }, id) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.completeTask(id);
      commit('UPSERT_TASK', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },

  async reopenTask({ commit }, id) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.reopenTask(id);
      commit('UPSERT_TASK', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },

  async createConversationTask({ commit }, { conversationId, ...taskData }) {
    commit('SET_UI_FLAG', { isCreating: true });
    try {
      const { data } = await PsrSalesTasksAPI.createConversationTask(
        conversationId,
        taskData
      );
      commit('UPSERT_CONVERSATION_TASK', {
        conversationId,
        task: data.payload,
      });
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isCreating: false });
    }
  },

  async updateConversationTask(
    { commit },
    { conversationId, taskId, ...taskData }
  ) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.updateConversationTask(
        conversationId,
        taskId,
        taskData
      );
      commit('UPSERT_CONVERSATION_TASK', {
        conversationId,
        task: data.payload,
      });
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },

  async deleteConversationTask({ commit }, { conversationId, taskId }) {
    commit('SET_UI_FLAG', { isDeleting: true });
    try {
      await PsrSalesTasksAPI.deleteConversationTask(conversationId, taskId);
      commit('REMOVE_CONVERSATION_TASK', { conversationId, taskId });
    } finally {
      commit('SET_UI_FLAG', { isDeleting: false });
    }
  },

  async completeConversationTask({ commit }, { conversationId, taskId }) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.completeConversationTask(
        conversationId,
        taskId
      );
      commit('UPSERT_CONVERSATION_TASK', {
        conversationId,
        task: data.payload,
      });
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },

  async reopenConversationTask({ commit }, { conversationId, taskId }) {
    commit('SET_UI_FLAG', { isUpdating: true });
    try {
      const { data } = await PsrSalesTasksAPI.reopenConversationTask(
        conversationId,
        taskId
      );
      commit('UPSERT_CONVERSATION_TASK', {
        conversationId,
        task: data.payload,
      });
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isUpdating: false });
    }
  },
};

export const mutations = {
  SET_UI_FLAG(_state, flags) {
    _state.uiFlags = { ..._state.uiFlags, ...flags };
  },

  SET_TASKS(_state, { tasks, counts }) {
    _state.tasks = tasks;
    _state.counts = counts || recomputeCounts(tasks);
  },

  SET_CONVERSATION_TASKS(_state, { conversationId, tasks, counts }) {
    _state.conversationTasks = {
      ..._state.conversationTasks,
      [conversationId]: tasks,
    };
    _state.conversationCounts = {
      ..._state.conversationCounts,
      [conversationId]: counts || recomputeCounts(tasks),
    };
  },

  UPSERT_TASK(_state, task) {
    if (!task) return;
    _state.tasks = upsertInList(_state.tasks, task);
    _state.counts = recomputeCounts(_state.tasks);

    const convId = task.conversation_display_id;
    if (convId && _state.conversationTasks[convId]) {
      const updated = upsertInList(_state.conversationTasks[convId], task);
      _state.conversationTasks = {
        ..._state.conversationTasks,
        [convId]: updated,
      };
      _state.conversationCounts = {
        ..._state.conversationCounts,
        [convId]: recomputeCounts(updated),
      };
    }
  },

  REMOVE_TASK(_state, { id }) {
    _state.tasks = _state.tasks.filter(task => task.id !== id);
    _state.counts = recomputeCounts(_state.tasks);

    Object.keys(_state.conversationTasks).forEach(convId => {
      const list = _state.conversationTasks[convId];
      if (list.some(task => task.id === id)) {
        const updated = list.filter(task => task.id !== id);
        _state.conversationTasks = {
          ..._state.conversationTasks,
          [convId]: updated,
        };
        _state.conversationCounts = {
          ..._state.conversationCounts,
          [convId]: recomputeCounts(updated),
        };
      }
    });
  },

  UPSERT_CONVERSATION_TASK(_state, { conversationId, task }) {
    if (!task) return;
    const existing = _state.conversationTasks[conversationId] || [];
    const updated = upsertInList(existing, task);
    _state.conversationTasks = {
      ..._state.conversationTasks,
      [conversationId]: updated,
    };
    _state.conversationCounts = {
      ..._state.conversationCounts,
      [conversationId]: recomputeCounts(updated),
    };

    if (_state.tasks.some(item => item.id === task.id)) {
      _state.tasks = upsertInList(_state.tasks, task);
      _state.counts = recomputeCounts(_state.tasks);
    }
  },

  REMOVE_CONVERSATION_TASK(_state, { conversationId, taskId }) {
    const existing = _state.conversationTasks[conversationId] || [];
    const updated = existing.filter(task => task.id !== taskId);
    _state.conversationTasks = {
      ..._state.conversationTasks,
      [conversationId]: updated,
    };
    _state.conversationCounts = {
      ..._state.conversationCounts,
      [conversationId]: recomputeCounts(updated),
    };

    if (_state.tasks.some(item => item.id === taskId)) {
      _state.tasks = _state.tasks.filter(task => task.id !== taskId);
      _state.counts = recomputeCounts(_state.tasks);
    }
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
