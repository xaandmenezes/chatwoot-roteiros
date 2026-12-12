import salesTasksModule from '../salesTasks';
import PsrSalesTasksAPI from 'dashboard/api/psrSalesTasks';

vi.mock('dashboard/api/psrSalesTasks', () => ({
  default: {
    getTasks: vi.fn(),
    createTask: vi.fn(),
    updateTask: vi.fn(),
    deleteTask: vi.fn(),
    completeTask: vi.fn(),
    reopenTask: vi.fn(),
    getConversationTasks: vi.fn(),
    createConversationTask: vi.fn(),
    updateConversationTask: vi.fn(),
    deleteConversationTask: vi.fn(),
    completeConversationTask: vi.fn(),
    reopenConversationTask: vi.fn(),
  },
}));

describe('salesTasks store module', () => {
  const { actions, mutations, getters } = salesTasksModule;

  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('fetches account-wide tasks and exposes counts and buckets', async () => {
    const localState = {
      ...salesTasksModule.state,
      tasks: [],
      counts: { overdue: 0, today: 0, upcoming: 0, completed: 0 },
      conversationTasks: {},
      conversationCounts: {},
      uiFlags: { ...salesTasksModule.state.uiFlags },
    };

    const overdueTask = {
      id: 1,
      title: 'Retornar cliente',
      bucket: 'overdue',
      due_at: '2026-12-10T10:00:00Z',
      status: 'pending',
    };
    const todayTask = {
      id: 2,
      title: 'Enviar roteiro',
      bucket: 'today',
      due_at: '2026-12-11T17:00:00Z',
      status: 'pending',
    };

    PsrSalesTasksAPI.getTasks.mockResolvedValue({
      data: {
        payload: [overdueTask, todayTask],
        meta: { counts: { overdue: 1, today: 1, upcoming: 0, completed: 0 } },
      },
    });

    const commit = vi.fn((type, payload) =>
      mutations[type](localState, payload)
    );
    await actions.fetchTasks({ commit });

    expect(getters.getOverdueCount(localState)).toBe(1);
    expect(getters.getTasksByBucket(localState)('overdue')).toEqual([
      overdueTask,
    ]);
    expect(getters.getTasksByBucket(localState)('today')).toEqual([todayTask]);
  });

  it('keeps conversation tasks and account tasks synced on complete/delete', async () => {
    const task = {
      id: 5,
      conversation_display_id: 42,
      title: 'Follow-up',
      bucket: 'overdue',
      due_at: '2026-12-10T10:00:00Z',
      status: 'pending',
    };
    const completedTask = {
      ...task,
      bucket: 'completed',
      status: 'completed',
    };

    const localState = {
      ...salesTasksModule.state,
      tasks: [task],
      counts: { overdue: 1, today: 0, upcoming: 0, completed: 0 },
      conversationTasks: { 42: [task] },
      conversationCounts: {
        42: { overdue: 1, today: 0, upcoming: 0, completed: 0 },
      },
      uiFlags: { ...salesTasksModule.state.uiFlags },
    };

    PsrSalesTasksAPI.completeConversationTask.mockResolvedValue({
      data: { payload: completedTask },
    });
    PsrSalesTasksAPI.deleteConversationTask.mockResolvedValue({});

    const commit = vi.fn((type, payload) =>
      mutations[type](localState, payload)
    );

    await actions.completeConversationTask(
      { commit },
      { conversationId: 42, taskId: 5 }
    );

    expect(getters.getOverdueCount(localState)).toBe(0);
    expect(getters.getCounts(localState).completed).toBe(1);
    expect(getters.getConversationCounts(localState)(42).completed).toBe(1);

    await actions.deleteConversationTask(
      { commit },
      { conversationId: 42, taskId: 5 }
    );

    expect(getters.getTasks(localState)).toEqual([]);
    expect(getters.getConversationTasks(localState)(42)).toEqual([]);
  });
});
