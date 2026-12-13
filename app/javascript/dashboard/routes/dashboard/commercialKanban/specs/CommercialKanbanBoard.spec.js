import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import { useAlert } from 'dashboard/composables';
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

const DEFAULT_STAGES = [
  {
    id: 1,
    name: 'Novo Lead',
    slug: 'novo-lead',
    position: 0,
    color: '#3B82F6',
    active: true,
  },
  {
    id: 2,
    name: 'Sondagem',
    slug: 'sondagem',
    position: 1,
    color: '#5B5BD6',
    active: true,
  },
  {
    id: 3,
    name: 'Negociação',
    slug: 'negociacao',
    position: 2,
    color: '#F59E0B',
    active: true,
  },
  {
    id: 4,
    name: 'Venda / Aguardando Pagamento',
    slug: 'venda-aguardando-pagamento',
    position: 3,
    color: '#14B8A6',
    active: true,
  },
  {
    id: 99,
    name: 'Arquivo Antigo',
    slug: 'arquivo-antigo',
    position: 4,
    color: '#64748B',
    active: false,
  },
];

const makeConversation = (overrides = {}) => ({
  id: 101,
  psr_funnel_stage_id: 1,
  temperatura_lead: 'quente',
  custom_attributes: { temperatura_lead: 'quente' },
  unread_count: 1,
  last_activity_at: '2026-12-11T14:00:00Z',
  contact: { id: 10, name: 'João Cliente', phone_number: '+5573999001122' },
  assignee: { id: 5, name: 'Ana Vendedora', thumbnail: '' },
  inbox: { id: 2, name: 'WhatsApp' },
  last_message: {
    id: 1,
    content: 'Olá, gostaria de saber os passeios',
    message_type: 'incoming',
    created_at: '2026-12-11T14:00:00Z',
  },
  ...overrides,
});

const META = {
  total_matching: 3,
  agents: [{ id: 5, name: 'Ana Vendedora', available_name: 'Ana' }],
  inboxes: [{ id: 2, name: 'WhatsApp' }],
  teams: [{ id: 7, name: 'Atendimento/Vendas' }],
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

const mountBoard = () => {
  const store = createBoardStore();
  const wrapper = mount(CommercialKanbanBoard, {
    global: {
      plugins: [store],
      stubs: {
        teleport: true,
        Icon: true,
        RouterLink: {
          props: ['to'],
          template: '<a :href="to"><slot /></a>',
        },
        Draggable: {
          name: 'Draggable',
          props: ['list', 'group', 'itemKey'],
          emits: ['change'],
          template: `
            <div data-testid="draggable-list">
              <template v-for="el in list" :key="el.id">
                <slot name="item" :element="el" />
              </template>
              <slot name="footer" />
            </div>
          `,
        },
      },
    },
  });
  return { wrapper, store };
};

describe('CommercialKanbanBoard', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('fetches board on mount, renders active columns, and hides Sem etapa when all cards belong to active stages', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [
          makeConversation({ id: 101, psr_funnel_stage_id: 1 }),
          makeConversation({ id: 102, psr_funnel_stage_id: 3 }),
        ],
        meta: META,
      },
    });

    const { wrapper } = mountBoard();
    await flushPromises();

    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenCalledWith({
      status: 'open',
    });
    expect(wrapper.find('[data-testid="kanban-column-1"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="kanban-column-2"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="kanban-column-3"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="kanban-column-4"]').exists()).toBe(true);
    expect(wrapper.find('[data-testid="kanban-column-99"]').exists()).toBe(
      false
    );
    expect(
      wrapper.find('[data-testid="kanban-column-unassigned"]').exists()
    ).toBe(false);
    expect(wrapper.find('[data-testid="column-count-1"]').text()).toBe('1');
    expect(wrapper.find('[data-testid="column-count-3"]').text()).toBe('1');
  });

  it('renders Sem etapa column for null or inactive stage cards and shows inactive stage badge', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [
          makeConversation({ id: 201, psr_funnel_stage_id: null }),
          makeConversation({ id: 202, psr_funnel_stage_id: 99 }),
        ],
        meta: META,
      },
    });

    const { wrapper } = mountBoard();
    await flushPromises();

    const unassignedCol = wrapper.find(
      '[data-testid="kanban-column-unassigned"]'
    );
    expect(unassignedCol.exists()).toBe(true);
    expect(wrapper.find('[data-testid="column-count-unassigned"]').text()).toBe(
      '2'
    );
    expect(
      unassignedCol
        .find(
          '[data-testid="kanban-card-202"] [data-testid="inactive-stage-badge"]'
        )
        .text()
    ).toContain('Etapa inativa: Arquivo Antigo');
  });

  it('moves card optimistically via dropdown and reverts with alert when API fails', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [makeConversation({ id: 101, psr_funnel_stage_id: 1 })],
        meta: META,
      },
    });
    PsrCommercialKanbanAPI.updateConversationStage
      .mockResolvedValueOnce({ data: { id: 101, psr_funnel_stage_id: 2 } })
      .mockRejectedValueOnce(new Error('Network error'));

    const { wrapper } = mountBoard();
    await flushPromises();

    const select = wrapper.find(
      '[data-testid="kanban-card-101"] [data-testid="card-stage-select"]'
    );
    await select.setValue('2');
    await flushPromises();

    expect(PsrCommercialKanbanAPI.updateConversationStage).toHaveBeenCalledWith(
      101,
      2
    );
    expect(wrapper.find('[data-testid="column-count-1"]').text()).toBe('0');
    expect(wrapper.find('[data-testid="column-count-2"]').text()).toBe('1');

    // Attempt move to stage 3 which rejects -> should revert to stage 2 and alert
    await wrapper
      .find('[data-testid="kanban-card-101"] [data-testid="card-stage-select"]')
      .setValue('3');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith(
      'Não foi possível alterar a etapa da conversa.'
    );
    expect(wrapper.find('[data-testid="column-count-2"]').text()).toBe('1');
    expect(wrapper.find('[data-testid="column-count-3"]').text()).toBe('0');
  });

  it('moves card when vuedraggable emits added change event', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [makeConversation({ id: 101, psr_funnel_stage_id: 1 })],
        meta: META,
      },
    });
    PsrCommercialKanbanAPI.updateConversationStage.mockResolvedValue({
      data: { id: 101, psr_funnel_stage_id: 3 },
    });

    const { wrapper } = mountBoard();
    await flushPromises();

    const stage3Draggable = wrapper
      .find('[data-testid="kanban-column-3"]')
      .findComponent({ name: 'Draggable' });
    stage3Draggable.vm.$emit('change', {
      added: { element: { id: 101 }, newIndex: 0 },
    });
    await flushPromises();

    expect(PsrCommercialKanbanAPI.updateConversationStage).toHaveBeenCalledWith(
      101,
      3
    );
    expect(wrapper.find('[data-testid="column-count-3"]').text()).toBe('1');
  });

  it('applies temperature, status, team, assignee, and search filters and opens stages modal', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [],
        meta: META,
      },
    });

    const { wrapper } = mountBoard();
    await flushPromises();
    PsrCommercialKanbanAPI.getBoard.mockClear();

    await wrapper
      .find('[data-testid="temp-filter-muito quente"]')
      .trigger('click');
    await flushPromises();
    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'open',
      temperature: 'muito quente',
    });

    await wrapper.find('[data-testid="status-filter-select"]').setValue('all');
    await flushPromises();
    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'all',
      temperature: 'muito quente',
    });

    await wrapper.find('[data-testid="team-filter-select"]').setValue('7');
    await flushPromises();
    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'all',
      temperature: 'muito quente',
      team_id: '7',
    });

    await wrapper
      .find('[data-testid="assignee-filter-select"]')
      .setValue('unassigned');
    await flushPromises();
    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'all',
      temperature: 'muito quente',
      team_id: '7',
      assignee_id: 'unassigned',
    });

    const search = wrapper.find('[data-testid="kanban-search-input"]');
    await search.setValue('Porto Seguro');
    await search.trigger('keyup.enter');
    await flushPromises();
    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'all',
      temperature: 'muito quente',
      team_id: '7',
      assignee_id: 'unassigned',
      q: 'Porto Seguro',
    });

    await wrapper.find('[data-testid="manage-stages-btn"]').trigger('click');
    expect(wrapper.find('[data-testid="stages-manager-modal"]').exists()).toBe(
      true
    );
  });

  it('ignores concurrent move requests for the same in-flight card and rolls back cleanly', async () => {
    let rejectFirst;
    const firstPromise = new Promise((_, reject) => {
      rejectFirst = reject;
    });

    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [makeConversation({ id: 101, psr_funnel_stage_id: 1 })],
        meta: META,
      },
    });
    PsrCommercialKanbanAPI.updateConversationStage.mockReturnValueOnce(
      firstPromise
    );

    const { wrapper } = mountBoard();
    await flushPromises();

    // First drag 1 -> 2 (in flight)
    wrapper
      .find('[data-testid="kanban-column-2"]')
      .findComponent({ name: 'Draggable' })
      .vm.$emit('change', {
        added: { element: { id: 101 }, newIndex: 0 },
      });
    await flushPromises();

    // Concurrent drag 2 -> 3 while first is still pending -> ignored
    wrapper
      .find('[data-testid="kanban-column-3"]')
      .findComponent({ name: 'Draggable' })
      .vm.$emit('change', {
        added: { element: { id: 101 }, newIndex: 0 },
      });
    await flushPromises();

    expect(
      PsrCommercialKanbanAPI.updateConversationStage
    ).toHaveBeenCalledTimes(1);

    rejectFirst(new Error('422'));
    await flushPromises();

    expect(wrapper.find('[data-testid="column-count-1"]').text()).toBe('1');
    expect(wrapper.find('[data-testid="column-count-2"]').text()).toBe('0');
    expect(wrapper.find('[data-testid="column-count-3"]').text()).toBe('0');
  });

  it('defaults assignee filter to current user on mount and lets user switch to all or another agent', async () => {
    PsrCommercialKanbanAPI.getBoard.mockResolvedValue({
      data: {
        stages: DEFAULT_STAGES,
        conversations: [makeConversation()],
        meta: META,
      },
    });

    const store = createStore({
      getters: {
        getCurrentAccountId: () => 1,
        getCurrentUserID: () => 5,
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

    const wrapper = mount(CommercialKanbanBoard, {
      global: {
        plugins: [store],
        stubs: {
          Draggable: {
            name: 'Draggable',
            props: ['modelValue'],
            template:
              '<div><slot name="item" v-for="el in modelValue" :key="el.id" :element="el" /></div>',
          },
          CommercialKanbanCard: true,
          CommercialStagesManagerModal: true,
          Button: true,
          Icon: true,
        },
      },
    });
    await flushPromises();

    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenCalledWith({
      status: 'open',
      assignee_id: '5',
    });
    expect(
      wrapper.find('[data-testid="assignee-filter-select"]').element.value
    ).toBe('5');
    expect(wrapper.find('[data-testid="clear-filters-btn"]').exists()).toBe(
      false
    );

    await wrapper.find('[data-testid="assignee-filter-select"]').setValue('');
    await flushPromises();

    expect(PsrCommercialKanbanAPI.getBoard).toHaveBeenLastCalledWith({
      status: 'open',
    });
    expect(wrapper.find('[data-testid="clear-filters-btn"]').exists()).toBe(
      true
    );
  });
});
