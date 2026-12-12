import PsrCommercialKanbanAPI from 'dashboard/api/psrCommercialKanban';

const pendingStagesRequests = new Map();
let latestBoardRequestId = 0;

const DEFAULT_FILTERS = {
  status: 'open',
  temperature: '',
  assigneeId: '',
  inboxId: '',
  teamId: '',
  q: '',
};

const normalizeStageId = stageId => {
  if (stageId === null || stageId === undefined || stageId === '') {
    return null;
  }
  const parsed = Number(stageId);
  return Number.isNaN(parsed) ? null : parsed;
};

const sortStages = stages =>
  [...stages].sort((a, b) => (a.position ?? 0) - (b.position ?? 0));

export const state = {
  stages: [],
  stagesLoaded: false,
  stagesUrl: null,
  conversations: [],
  meta: {
    total_matching: 0,
    agents: [],
    inboxes: [],
    teams: [],
  },
  filters: { ...DEFAULT_FILTERS },
  uiFlags: {
    isFetching: false,
    isFetchingStages: false,
    isUpdatingStage: false,
    isSavingStage: false,
  },
};

export const getters = {
  getStages: _state => sortStages(_state.stages),
  getActiveStages: _state =>
    sortStages(_state.stages).filter(stage => stage.active !== false),
  getStageById: _state => id =>
    _state.stages.find(stage => stage.id === Number(id)),
  getStagesLoaded: _state => _state.stagesLoaded,
  getConversations: _state => _state.conversations,
  getMeta: _state => _state.meta,
  getFilters: _state => _state.filters,
  getUIFlags: _state => _state.uiFlags,
};

export const actions = {
  async fetchBoard({ commit, state: _state }, overrideFilters = {}) {
    latestBoardRequestId += 1;
    const requestId = latestBoardRequestId;
    const nextFilters = { ..._state.filters, ...overrideFilters };
    commit('SET_FILTERS', nextFilters);
    commit('SET_UI_FLAG', { isFetching: true });

    const params = {
      status: nextFilters.status || 'open',
    };
    if (nextFilters.temperature) params.temperature = nextFilters.temperature;
    if (nextFilters.assigneeId) params.assignee_id = nextFilters.assigneeId;
    if (nextFilters.inboxId) params.inbox_id = nextFilters.inboxId;
    if (nextFilters.teamId) params.team_id = nextFilters.teamId;
    if (nextFilters.q?.trim()) params.q = nextFilters.q.trim();

    try {
      const { data } = await PsrCommercialKanbanAPI.getBoard(params);
      if (requestId !== latestBoardRequestId) {
        return data;
      }
      commit('SET_BOARD_DATA', {
        data,
        stagesUrl: PsrCommercialKanbanAPI.url,
      });
      return data;
    } finally {
      if (requestId === latestBoardRequestId) {
        commit('SET_UI_FLAG', { isFetching: false });
      }
    }
  },

  async fetchStages({ commit, state: _state }, { force = false } = {}) {
    const requestUrl = PsrCommercialKanbanAPI.url;
    if (!force && _state.stagesLoaded && _state.stagesUrl === requestUrl) {
      return _state.stages;
    }

    if (!force && pendingStagesRequests.has(requestUrl)) {
      return pendingStagesRequests.get(requestUrl);
    }

    commit('SET_UI_FLAG', { isFetchingStages: true });
    const request = PsrCommercialKanbanAPI.getStages()
      .then(({ data }) => {
        const stages = data?.payload || [];
        commit('SET_STAGES', { stages, stagesUrl: requestUrl });
        return stages;
      })
      .finally(() => {
        if (pendingStagesRequests.get(requestUrl) === request) {
          pendingStagesRequests.delete(requestUrl);
        }
        commit('SET_UI_FLAG', { isFetchingStages: false });
      });

    pendingStagesRequests.set(requestUrl, request);
    return request;
  },

  async updateConversationStage(
    { commit, state: _state, rootState },
    { conversationId, stageId }
  ) {
    const numericId = Number(conversationId);
    const nextStageId = normalizeStageId(stageId);

    const kanbanConv = _state.conversations.find(c => c.id === numericId);
    const storeConv = rootState?.conversations?.allConversations?.find(
      c => c.id === numericId
    );
    const previousStageId =
      kanbanConv?.psr_funnel_stage_id ?? storeConv?.psr_funnel_stage_id ?? null;

    commit('SET_UI_FLAG', { isUpdatingStage: true });
    commit('UPDATE_CONVERSATION_STAGE', {
      conversationId: numericId,
      stageId: nextStageId,
    });
    commit(
      'UPDATE_CONVERSATION_FUNNEL_STAGE',
      {
        conversationId: numericId,
        stageId: nextStageId,
      },
      { root: true }
    );

    try {
      const { data } = await PsrCommercialKanbanAPI.updateConversationStage(
        numericId,
        nextStageId
      );
      const authoritativeStageId = normalizeStageId(data?.psr_funnel_stage_id);
      commit('UPDATE_CONVERSATION_STAGE', {
        conversationId: numericId,
        stageId: authoritativeStageId,
      });
      commit(
        'UPDATE_CONVERSATION_FUNNEL_STAGE',
        {
          conversationId: numericId,
          stageId: authoritativeStageId,
        },
        { root: true }
      );
      return data;
    } catch (error) {
      commit('UPDATE_CONVERSATION_STAGE', {
        conversationId: numericId,
        stageId: previousStageId,
      });
      commit(
        'UPDATE_CONVERSATION_FUNNEL_STAGE',
        {
          conversationId: numericId,
          stageId: previousStageId,
        },
        { root: true }
      );
      throw error;
    } finally {
      commit('SET_UI_FLAG', { isUpdatingStage: false });
    }
  },

  async createStage({ commit }, stageData) {
    commit('SET_UI_FLAG', { isSavingStage: true });
    try {
      const { data } = await PsrCommercialKanbanAPI.createStage(stageData);
      commit('ADD_STAGE', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isSavingStage: false });
    }
  },

  async updateStage({ commit }, { id, ...stageData }) {
    commit('SET_UI_FLAG', { isSavingStage: true });
    try {
      const { data } = await PsrCommercialKanbanAPI.updateStage(id, stageData);
      commit('UPDATE_STAGE', data.payload);
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isSavingStage: false });
    }
  },

  async deleteStage({ commit }, id) {
    commit('SET_UI_FLAG', { isSavingStage: true });
    try {
      await PsrCommercialKanbanAPI.deleteStage(id);
      commit('DELETE_STAGE', Number(id));
    } finally {
      commit('SET_UI_FLAG', { isSavingStage: false });
    }
  },

  async reorderStages({ commit }, orderedIds) {
    commit('SET_UI_FLAG', { isSavingStage: true });
    try {
      const { data } = await PsrCommercialKanbanAPI.reorderStages(orderedIds);
      commit('SET_STAGES', {
        stages: data.payload || [],
        stagesUrl: PsrCommercialKanbanAPI.url,
      });
      return data.payload;
    } finally {
      commit('SET_UI_FLAG', { isSavingStage: false });
    }
  },

  syncConversationTemperature(
    { commit },
    { conversationId, customAttributes }
  ) {
    commit('UPDATE_CONVERSATION_TEMPERATURE', {
      conversationId: Number(conversationId),
      customAttributes: customAttributes || {},
    });
  },

  setFilters({ commit }, filters) {
    commit('SET_FILTERS', filters);
  },

  resetFilters({ commit }) {
    commit('RESET_FILTERS');
  },
};

export const mutations = {
  SET_UI_FLAG(_state, flags) {
    _state.uiFlags = { ..._state.uiFlags, ...flags };
  },

  SET_STAGES(_state, { stages, stagesUrl = null }) {
    _state.stages = sortStages(stages);
    _state.stagesLoaded = true;
    _state.stagesUrl = stagesUrl;
  },

  SET_BOARD_DATA(_state, { data, stagesUrl = null }) {
    _state.stages = sortStages(data?.stages || []);
    _state.stagesLoaded = true;
    _state.stagesUrl = stagesUrl;
    _state.conversations = data?.conversations || [];
    _state.meta = {
      total_matching: 0,
      agents: [],
      inboxes: [],
      teams: [],
      ...(data?.meta || {}),
    };
  },

  ADD_STAGE(_state, stage) {
    if (!stage) return;
    _state.stages = sortStages([..._state.stages, stage]);
  },

  UPDATE_STAGE(_state, stage) {
    if (!stage) return;
    const exists = _state.stages.some(item => item.id === stage.id);
    _state.stages = sortStages(
      exists
        ? _state.stages.map(item => (item.id === stage.id ? stage : item))
        : [..._state.stages, stage]
    );
  },

  DELETE_STAGE(_state, stageId) {
    _state.stages = _state.stages.filter(stage => stage.id !== stageId);
    _state.conversations = _state.conversations.map(conv =>
      conv.psr_funnel_stage_id === stageId
        ? { ...conv, psr_funnel_stage_id: null }
        : conv
    );
  },

  UPDATE_CONVERSATION_STAGE(_state, { conversationId, stageId }) {
    const conv = _state.conversations.find(c => c.id === conversationId);
    if (conv) {
      conv.psr_funnel_stage_id = stageId;
    }
  },

  UPDATE_CONVERSATION_TEMPERATURE(
    _state,
    { conversationId, customAttributes }
  ) {
    const conv = _state.conversations.find(c => c.id === conversationId);
    if (conv) {
      const merged = {
        ...(conv.custom_attributes || {}),
        ...(customAttributes || {}),
      };
      Object.keys(merged).forEach(key => {
        if (
          merged[key] === undefined ||
          merged[key] === null ||
          merged[key] === ''
        ) {
          delete merged[key];
        }
      });
      conv.custom_attributes = merged;
      conv.temperatura_lead = merged.temperatura_lead ?? null;
    }
  },

  SET_FILTERS(_state, filters) {
    _state.filters = { ..._state.filters, ...filters };
  },

  RESET_FILTERS(_state) {
    _state.filters = { ...DEFAULT_FILTERS };
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
