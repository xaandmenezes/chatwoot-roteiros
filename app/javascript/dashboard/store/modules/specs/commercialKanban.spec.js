import commercialKanbanModule from '../commercialKanban';
import PsrCommercialKanbanAPI from 'dashboard/api/psrCommercialKanban';

vi.mock('dashboard/api/psrCommercialKanban', () => ({
  default: {
    url: '/api/v1/accounts/1/psr/commercial_kanban',
    getBoard: vi.fn(),
    getStages: vi.fn(),
    createStage: vi.fn(),
    updateStage: vi.fn(),
    deleteStage: vi.fn(),
    reorderStages: vi.fn(),
    updateConversationStage: vi.fn(),
  },
}));

describe('commercialKanban store module', () => {
  const { actions, mutations, getters } = commercialKanbanModule;

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('fetches stages and deduplicates concurrent or cached requests per account URL', async () => {
    const localState = {
      ...commercialKanbanModule.state,
      stages: [],
      stagesLoaded: false,
      stagesUrl: null,
      uiFlags: { ...commercialKanbanModule.state.uiFlags },
    };

    const stagesPayload = [
      { id: 2, name: 'Sondagem', position: 1, active: true },
      { id: 1, name: 'Novo Lead', position: 0, active: true },
    ];
    PsrCommercialKanbanAPI.getStages.mockResolvedValue({
      data: { payload: stagesPayload },
    });

    const commit = vi.fn((type, payload) =>
      mutations[type](localState, payload)
    );

    await Promise.all([
      actions.fetchStages({ commit, state: localState }),
      actions.fetchStages({ commit, state: localState }),
    ]);

    expect(PsrCommercialKanbanAPI.getStages).toHaveBeenCalledTimes(1);
    expect(getters.getActiveStages(localState).map(s => s.id)).toEqual([1, 2]);

    await actions.fetchStages({ commit, state: localState });
    expect(PsrCommercialKanbanAPI.getStages).toHaveBeenCalledTimes(1);
  });

  it('optimistically updates and rolls back conversation stage on API failure', async () => {
    const localState = {
      ...commercialKanbanModule.state,
      conversations: [{ id: 10, psr_funnel_stage_id: 1 }],
      uiFlags: { ...commercialKanbanModule.state.uiFlags },
    };
    const rootState = {
      conversations: {
        allConversations: [{ id: 10, psr_funnel_stage_id: 1 }],
      },
    };
    const commit = vi.fn((type, payload) => {
      if (mutations[type]) {
        mutations[type](localState, payload);
      }
    });

    PsrCommercialKanbanAPI.updateConversationStage.mockRejectedValue(
      new Error('Network error')
    );

    await expect(
      actions.updateConversationStage(
        { commit, state: localState, rootState },
        { conversationId: 10, stageId: 3 }
      )
    ).rejects.toThrow('Network error');

    expect(localState.conversations[0].psr_funnel_stage_id).toBe(1);
    expect(commit).toHaveBeenCalledWith(
      'UPDATE_CONVERSATION_FUNNEL_STAGE',
      { conversationId: 10, stageId: 3 },
      { root: true }
    );
    expect(commit).toHaveBeenCalledWith(
      'UPDATE_CONVERSATION_FUNNEL_STAGE',
      { conversationId: 10, stageId: 1 },
      { root: true }
    );
    expect(commit).toHaveBeenLastCalledWith('SET_UI_FLAG', {
      isUpdatingStage: false,
    });
  });

  it('preserves other custom_attributes and deletes cleared keys on UPDATE_CONVERSATION_TEMPERATURE', () => {
    const localState = {
      ...commercialKanbanModule.state,
      conversations: [
        {
          id: 10,
          temperatura_lead: 'morno',
          custom_attributes: {
            temperatura_lead: 'morno',
            lead_origin_source: 'instagram',
          },
        },
      ],
    };

    mutations.UPDATE_CONVERSATION_TEMPERATURE(localState, {
      conversationId: 10,
      customAttributes: { temperatura_lead: 'quente' },
    });
    expect(localState.conversations[0].custom_attributes).toEqual({
      temperatura_lead: 'quente',
      lead_origin_source: 'instagram',
    });

    mutations.UPDATE_CONVERSATION_TEMPERATURE(localState, {
      conversationId: 10,
      customAttributes: { temperatura_lead: '' },
    });
    expect(localState.conversations[0].temperatura_lead).toBeNull();
    expect(localState.conversations[0].custom_attributes).toEqual({
      lead_origin_source: 'instagram',
    });
    expect(
      Object.hasOwn(
        localState.conversations[0].custom_attributes,
        'temperatura_lead'
      )
    ).toBe(false);
  });
});
