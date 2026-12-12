import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { describe, it, expect, beforeEach, vi } from 'vitest';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import SalesTasksPanel from '../SalesTasksPanel.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: key => key,
    locale: { value: 'pt_BR' },
  }),
}));

const buildStore = ({
  tasks = [],
  role = 'agent',
  onFetch = vi.fn().mockResolvedValue({ payload: tasks }),
  onCreate = vi.fn().mockResolvedValue({ id: 99 }),
  onUpdate = vi.fn().mockResolvedValue({ id: 1 }),
  onDelete = vi.fn().mockResolvedValue(),
  onComplete = vi.fn().mockResolvedValue({ id: 1, status: 'completed' }),
  onReopen = vi.fn().mockResolvedValue({ id: 1, status: 'pending' }),
} = {}) =>
  createStore({
    modules: {
      salesTasks: {
        namespaced: true,
        state: () => ({
          conversationTasks: { 42: tasks },
          uiFlags: {
            isFetchingConversation: false,
            isCreating: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
        getters: {
          getConversationTasks: state => id =>
            state.conversationTasks[id] || [],
          getUIFlags: state => state.uiFlags,
        },
        actions: {
          fetchConversationTasks: onFetch,
          createConversationTask: onCreate,
          updateConversationTask: onUpdate,
          deleteConversationTask: onDelete,
          completeConversationTask: onComplete,
          reopenConversationTask: onReopen,
        },
      },
    },
    getters: {
      getCurrentRole: () => role,
    },
  });

describe('SalesTasksPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('fetches conversation tasks on mount and highlights overdue items', async () => {
    const onFetch = vi.fn().mockResolvedValue({});
    const store = buildStore({
      onFetch,
      tasks: [
        {
          id: 1,
          title: 'Ligar para confirmar embarque',
          description: 'Prioridade alta',
          due_at: '2026-12-10T12:00:00Z',
          status: 'pending',
          bucket: 'overdue',
          is_overdue: true,
        },
        {
          id: 2,
          title: 'Enviar voucher',
          due_at: '2026-12-12T15:00:00Z',
          status: 'completed',
          bucket: 'completed',
          is_overdue: false,
        },
      ],
    });

    const wrapper = mount(SalesTasksPanel, {
      props: { conversationId: 42 },
      global: { plugins: [store] },
    });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      params: {},
    });

    const overdueItem = wrapper.get('[data-test="sales-task-item-1"]');
    expect(overdueItem.classes()).toContain('border-n-ruby-6');
    expect(wrapper.find('[data-test="overdue-badge-1"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="overdue-badge-2"]').exists()).toBe(false);
    expect(wrapper.find('[data-test="toggle-scope"]').exists()).toBe(false);
  });

  it('creates a conversation task with inline quick-create form and presets', async () => {
    const onCreate = vi.fn().mockResolvedValue({ id: 10 });
    const store = buildStore({ onCreate });

    const wrapper = mount(SalesTasksPanel, {
      props: { conversationId: 42 },
      global: { plugins: [store] },
    });
    await flushPromises();

    await wrapper.get('[data-test="toggle-create-task"]').trigger('click');
    await wrapper
      .get('[data-test="new-task-title"]')
      .setValue('Enviar roteiro atualizado');
    await wrapper
      .get('[data-test="new-task-description"]')
      .setValue('Incluir passeio de escuna');
    await wrapper.get('[data-test="preset-tomorrow-9h"]').trigger('click');
    expect(wrapper.get('[data-test="new-task-due-at"]').element.value).toMatch(
      /T09:00$/
    );
    await wrapper.get('[data-test="create-task-form"]').trigger('submit');
    await flushPromises();

    expect(onCreate).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        conversationId: 42,
        title: 'Enviar roteiro atualizado',
        description: 'Incluir passeio de escuna',
        due_at: expect.any(String),
      })
    );
  });

  it('toggles completion, edits inline, and deletes tasks', async () => {
    const onComplete = vi.fn().mockResolvedValue({});
    const onReopen = vi.fn().mockResolvedValue({});
    const onUpdate = vi.fn().mockResolvedValue({});
    const onDelete = vi.fn().mockResolvedValue({});
    const store = buildStore({
      onComplete,
      onReopen,
      onUpdate,
      onDelete,
      tasks: [
        {
          id: 5,
          title: 'Cobrar sinal',
          description: '',
          due_at: '2026-12-11T17:00:00Z',
          status: 'pending',
          bucket: 'today',
          is_overdue: false,
        },
        {
          id: 6,
          title: 'Confirmar reserva',
          due_at: '2026-12-11T10:00:00Z',
          status: 'completed',
          bucket: 'completed',
          is_overdue: false,
        },
      ],
    });

    const wrapper = mount(SalesTasksPanel, {
      props: { conversationId: 42 },
      global: { plugins: [store] },
    });
    await flushPromises();

    await wrapper.get('[data-test="toggle-complete-task-5"]').trigger('click');
    expect(onComplete).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      taskId: 5,
    });

    await wrapper.get('[data-test="toggle-complete-task-6"]').trigger('click');
    expect(onReopen).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      taskId: 6,
    });

    await wrapper.get('[data-test="edit-task-5"]').trigger('click');
    await wrapper
      .get('[data-test="edit-task-title-5"]')
      .setValue('Cobrar entrada via PIX');
    await wrapper.get('[data-test="edit-task-form-5"]').trigger('submit');
    await flushPromises();

    expect(onUpdate).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        conversationId: 42,
        taskId: 5,
        title: 'Cobrar entrada via PIX',
      })
    );

    await wrapper.get('[data-test="delete-task-5"]').trigger('click');
    expect(onDelete).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      taskId: 5,
    });
  });

  it('allows administrators to toggle scope=all and displays owner badge', async () => {
    const onFetch = vi.fn().mockResolvedValue({});
    const store = buildStore({
      role: 'administrator',
      onFetch,
      tasks: [
        {
          id: 9,
          title: 'Retornar lead',
          due_at: '2026-12-11T18:00:00Z',
          status: 'pending',
          bucket: 'today',
          is_overdue: false,
          assignee: { id: 7, name: 'Vendedora Ana' },
        },
      ],
    });

    const wrapper = mount(SalesTasksPanel, {
      props: { conversationId: 42 },
      global: { plugins: [store] },
    });
    await flushPromises();

    expect(wrapper.find('[data-test="task-owner-9"]').exists()).toBe(false);

    await wrapper.get('[data-test="toggle-scope"]').trigger('click');
    await flushPromises();

    expect(onFetch).toHaveBeenLastCalledWith(expect.anything(), {
      conversationId: 42,
      params: { scope: 'all' },
    });
    expect(wrapper.get('[data-test="task-owner-9"]').text()).toContain(
      'Vendedora Ana'
    );
  });

  it('refreshes tasks when BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION is emitted', async () => {
    const onFetch = vi.fn().mockResolvedValue({});
    const store = buildStore({ onFetch });

    const wrapper = mount(SalesTasksPanel, {
      props: { conversationId: 42 },
      global: { plugins: [store] },
    });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledTimes(1);

    emitter.emit(BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION, { id: 100 });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledTimes(2);
    wrapper.unmount();
  });
});
