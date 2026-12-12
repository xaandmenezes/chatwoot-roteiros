import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import commercialKanbanModule from 'dashboard/store/modules/commercialKanban';
import PsrCommercialKanbanAPI from 'dashboard/api/psrCommercialKanban';
import CommercialKanbanBoard from '../CommercialKanbanBoard.vue';

withFullI18n('pt_BR');

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: { accountId: '1' } }),
}));

vi.mock('dashboard/api/psrCommercialKanban', () => ({
  default: {
    url: '/api/v1/accounts/1/psr/commercial_kanban',
    getBoard: vi.fn(),
    getStages: vi.fn(),
    updateConversationStage: vi.fn(),
    createStage: vi.fn(),
    updateStage: vi.fn(),
    deleteStage: vi.fn(),
    reorderStages: vi.fn(),
  },
}));

const STAGES = [
  { id: 1, name: 'Novo Lead', position: 0, color: '#3B82F6', active: true },
  { id: 2, name: 'Sondagem', position: 1, color: '#5B5BD6', active: true },
  { id: 3, name: 'Negociação', position: 2, color: '#F59E0B', active: true },
];

const deferred = () => {
  let resolve;
  let reject;
  const promise = new Promise((res, rej) => {
    resolve = res;
    reject = rej;
  });
  return { promise, resolve, reject };
};

const createBoardStore = () =>
  createStore({
    getters: {
      getCurrentAccountId: () => 1,
    },
    mutations: {
      UPDATE_CONVERSATION_FUNNEL_STAGE: () => {},
    },
    modules: {
      commercialKanban: {
        ...commercialKanbanModule,
        state: () => ({
          stages: [],
          stagesLoaded: false,
          stagesUrl: null,
          conversations: [],
          meta: { total_matching: 0, agents: [], inboxes: [], teams: [] },
          filters: {
            status: 'open',
            temperature: '',
            assigneeId: '',
            inboxId: '',
            teamId: '',
            q: '',
          },
          uiFlags: {
            isFetching: false,
            isFetchingStages: false,
            isUpdatingStage: false,
            isSavingStage: false,
          },
        }),
      },
    },
  });

describe('CommercialKanban regression probes', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('preserves existing custom_attributes when syncConversationTemperature updates or clears temperatura_lead', () => {
    const localState = {
      ...commercialKanbanModule.state,
      conversations: [
        {
          id: 101,
          temperatura_lead: 'morno',
          custom_attributes: {
            temperatura_lead: 'morno',
            lead_origin_source: 'instagram',
            lead_origin_campaign: 'verao-2026',
          },
        },
      ],
    };

    commercialKanbanModule.mutations.UPDATE_CONVERSATION_TEMPERATURE(
      localState,
      {
        conversationId: 101,
        customAttributes: { temperatura_lead: 'quente' },
      }
    );

    expect(localState.conversations[0].custom_attributes).toEqual({
      temperatura_lead: 'quente',
      lead_origin_source: 'instagram',
      lead_origin_campaign: 'verao-2026',
    });

    commercialKanbanModule.mutations.UPDATE_CONVERSATION_TEMPERATURE(
      localState,
      {
        conversationId: 101,
        customAttributes: { temperatura_lead: undefined },
      }
    );

    expect(localState.conversations[0].temperatura_lead).toBeNull();
    expect(
      Object.hasOwn(
        localState.conversations[0].custom_attributes,
        'temperatura_lead'
      )
    ).toBe(false);
    expect(localState.conversations[0].custom_attributes).toEqual({
      lead_origin_source: 'instagram',
      lead_origin_campaign: 'verao-2026',
    });
  });

  it('ignores or guards concurrent drag moves for the same card while a move is already in-flight', async () => {
    const firstMove = deferred();
    const secondMove = deferred();
    secondMove.promise.catch(() => {});

    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: STAGES,
        conversations: [
          {
            id: 101,
            psr_funnel_stage_id: 1,
            custom_attributes: {},
            contact: { id: 1, name: 'João' },
          },
        ],
        meta: { total_matching: 1, agents: [], inboxes: [], teams: [] },
      },
    });
    PsrCommercialKanbanAPI.updateConversationStage
      .mockReturnValueOnce(firstMove.promise)
      .mockReturnValueOnce(secondMove.promise);

    const store = createBoardStore();
    const wrapper = mount(CommercialKanbanBoard, {
      global: {
        plugins: [store],
        stubs: {
          teleport: true,
          Icon: true,
          RouterLink: { props: ['to'], template: '<a><slot /></a>' },
          Draggable: {
            name: 'Draggable',
            props: ['list', 'group', 'itemKey', 'disabled'],
            emits: ['change'],
            template: `
              <div>
                <template v-for="el in list" :key="el.id">
                  <slot name="item" :element="el" />
                </template>
              </div>
            `,
          },
        },
      },
    });
    await flushPromises();

    // Drag 1 -> 2 (still in flight)
    wrapper
      .find('[data-testid="kanban-column-2"]')
      .findComponent({ name: 'Draggable' })
      .vm.$emit('change', { added: { element: { id: 101 } } });
    await flushPromises();

    // Drag 2 -> 3 while first request is still pending
    wrapper
      .find('[data-testid="kanban-column-3"]')
      .findComponent({ name: 'Draggable' })
      .vm.$emit('change', { added: { element: { id: 101 } } });
    await flushPromises();

    // Second drag while in-flight is ignored; only the first request fires
    expect(
      PsrCommercialKanbanAPI.updateConversationStage
    ).toHaveBeenCalledTimes(1);

    firstMove.reject(new Error('422'));
    secondMove.reject(new Error('500'));
    await flushPromises();

    // Card MUST revert all the way back to original stage 1 (not get stuck in stage 2)
    expect(wrapper.find('[data-testid="column-count-1"]').text()).toBe('1');
    expect(wrapper.find('[data-testid="column-count-2"]').text()).toBe('0');
    expect(wrapper.find('[data-testid="column-count-3"]').text()).toBe('0');
  });

  it('does not let an older slower fetchBoard response overwrite a newer filter response', async () => {
    const slowWarmRequest = deferred();
    const fastHotRequest = deferred();

    PsrCommercialKanbanAPI.getBoard
      .mockReturnValueOnce(slowWarmRequest.promise)
      .mockReturnValueOnce(fastHotRequest.promise);

    const localState = {
      ...commercialKanbanModule.state,
      stages: [],
      conversations: [],
      filters: { ...commercialKanbanModule.state.filters },
      uiFlags: { ...commercialKanbanModule.state.uiFlags },
    };
    const commit = (type, payload) =>
      commercialKanbanModule.mutations[type](localState, payload);

    const p1 = commercialKanbanModule.actions.fetchBoard(
      { commit, state: localState },
      { temperature: 'morno' }
    );
    const p2 = commercialKanbanModule.actions.fetchBoard(
      { commit, state: localState },
      { temperature: 'quente' }
    );

    // Newer 'quente' resolves first
    fastHotRequest.resolve({
      data: {
        stages: STAGES,
        conversations: [{ id: 202, temperatura_lead: 'quente' }],
        meta: { total_matching: 1, agents: [], inboxes: [], teams: [] },
      },
    });
    await p2;

    // Older 'morno' resolves last
    slowWarmRequest.resolve({
      data: {
        stages: STAGES,
        conversations: [{ id: 101, temperatura_lead: 'morno' }],
        meta: { total_matching: 1, agents: [], inboxes: [], teams: [] },
      },
    });
    await p1;

    expect(localState.filters.temperature).toBe('quente');
    expect(localState.conversations.map(c => c.id)).toEqual([202]);
  });
});
