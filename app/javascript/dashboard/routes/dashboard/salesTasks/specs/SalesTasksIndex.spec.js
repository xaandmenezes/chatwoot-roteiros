import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { describe, it, expect, beforeEach, vi } from 'vitest';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { emitter } from 'shared/helpers/mitt';
import SalesTasksIndex from '../SalesTasksIndex.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: key => key,
    locale: { value: 'pt_BR' },
  }),
}));

const RouterLinkStub = {
  name: 'RouterLink',
  props: ['to'],
  template: "<a :href=\"typeof to === 'string' ? to : ''\"><slot /></a>",
};

const buildStore = ({
  tasks = [],
  counts = { overdue: 0, today: 0, upcoming: 0, completed: 0 },
  onFetch = vi.fn().mockResolvedValue({ payload: tasks }),
  onComplete = vi.fn().mockResolvedValue({}),
  onReopen = vi.fn().mockResolvedValue({}),
  onUpdate = vi.fn().mockResolvedValue({}),
  onDelete = vi.fn().mockResolvedValue({}),
} = {}) =>
  createStore({
    modules: {
      salesTasks: {
        namespaced: true,
        state: () => ({
          tasks,
          counts,
          uiFlags: {
            isFetching: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
        getters: {
          getTasks: state => state.tasks,
          getCounts: state => state.counts,
          getUIFlags: state => state.uiFlags,
        },
        actions: {
          fetchTasks: onFetch,
          completeTask: onComplete,
          reopenTask: onReopen,
          updateTask: onUpdate,
          deleteTask: onDelete,
        },
      },
    },
    getters: {
      getCurrentAccountId: () => 1,
    },
  });

const sampleTasks = [
  {
    id: 1,
    title: 'Retornar orçamento vencido',
    description: 'Cliente aguardando valores de mergulho',
    due_at: '2026-12-10T10:00:00Z',
    status: 'pending',
    bucket: 'overdue',
    is_overdue: true,
    conversation_display_id: 42,
    contact: { id: 10, name: 'Maria Silva', phone_number: '+5573999990001' },
  },
  {
    id: 2,
    title: 'Enviar opções de passeio hoje',
    due_at: '2026-12-11T17:00:00Z',
    status: 'pending',
    bucket: 'today',
    is_overdue: false,
    conversation_display_id: null,
    contact: { id: 11, name: 'João Souza', phone_number: '+5573999990002' },
  },
  {
    id: 3,
    title: 'Confirmar transfer',
    due_at: '2026-12-14T09:00:00Z',
    status: 'pending',
    bucket: 'upcoming',
    is_overdue: false,
    conversation_display_id: 88,
    contact: { id: 12, name: 'Carla Dias' },
  },
  {
    id: 4,
    title: 'Enviar contrato assinado',
    due_at: '2026-12-09T12:00:00Z',
    status: 'completed',
    bucket: 'completed',
    is_overdue: false,
    conversation_display_id: 99,
    contact: { id: 13, name: 'Pedro Lima' },
  },
];

describe('SalesTasksIndex', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('groups pending tasks into overdue, today, and upcoming with ruby highlight on overdue', async () => {
    const onFetch = vi.fn().mockResolvedValue({});
    const store = buildStore({
      tasks: sampleTasks,
      counts: { overdue: 1, today: 1, upcoming: 1, completed: 1 },
      onFetch,
    });

    const wrapper = mount(SalesTasksIndex, {
      global: {
        plugins: [store],
        stubs: { RouterLink: RouterLinkStub },
      },
    });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledTimes(1);
    expect(wrapper.get('[data-test="header-overdue-badge"]').text()).toContain(
      '1'
    );

    const overdueSection = wrapper.get('[data-test="bucket-section-overdue"]');
    expect(overdueSection.classes()).toContain('border-n-ruby-6');
    expect(overdueSection.classes()).toContain('bg-n-ruby-2/50');
    expect(overdueSection.find('[data-test="task-card-1"]').exists()).toBe(
      true
    );
    expect(wrapper.get('[data-test="task-card-1"]').classes()).toContain(
      'border-n-ruby-6'
    );
    expect(wrapper.find('[data-test="task-overdue-badge-1"]').exists()).toBe(
      true
    );

    expect(
      wrapper
        .get('[data-test="bucket-section-today"]')
        .find('[data-test="task-card-2"]')
        .exists()
    ).toBe(true);
    expect(
      wrapper
        .get('[data-test="bucket-section-upcoming"]')
        .find('[data-test="task-card-3"]')
        .exists()
    ).toBe(true);

    expect(wrapper.get('[data-test="task-contact-1"]').text()).toContain(
      'Maria Silva'
    );
    expect(
      wrapper.get('[data-test="open-conversation-1"]').attributes('href')
    ).toBe('/app/accounts/1/conversations/42');
    expect(wrapper.find('[data-test="open-conversation-2"]').exists()).toBe(
      false
    );
  });

  it('switches to completed tab and supports complete, reopen, edit, delete, and search', async () => {
    const onComplete = vi.fn().mockResolvedValue({});
    const onReopen = vi.fn().mockResolvedValue({});
    const onUpdate = vi.fn().mockResolvedValue({});
    const onDelete = vi.fn().mockResolvedValue({});
    const store = buildStore({
      tasks: sampleTasks,
      counts: { overdue: 1, today: 1, upcoming: 1, completed: 1 },
      onComplete,
      onReopen,
      onUpdate,
      onDelete,
    });

    const wrapper = mount(SalesTasksIndex, {
      global: {
        plugins: [store],
        stubs: { RouterLink: RouterLinkStub },
      },
    });
    await flushPromises();

    await wrapper.get('[data-test="complete-task-1"]').trigger('click');
    expect(onComplete).toHaveBeenCalledWith(expect.anything(), 1);

    await wrapper.get('[data-test="edit-task-2"]').trigger('click');
    await wrapper
      .get('[data-test="edit-task-title-2"]')
      .setValue('Enviar roteiro VIP');
    await wrapper.get('[data-test="edit-task-form-2"]').trigger('submit');
    await flushPromises();

    expect(onUpdate).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        id: 2,
        title: 'Enviar roteiro VIP',
      })
    );

    await wrapper.get('[data-test="delete-task-3"]').trigger('click');
    expect(onDelete).toHaveBeenCalledWith(expect.anything(), 3);

    await wrapper.get('[data-test="tasks-search-input"]').setValue('Maria');
    expect(wrapper.find('[data-test="task-card-1"]').exists()).toBe(true);
    expect(wrapper.find('[data-test="task-card-2"]').exists()).toBe(false);

    await wrapper.get('[data-test="tasks-search-input"]').setValue('');
    await wrapper.get('[data-test="tab-completed"]').trigger('click');

    expect(
      wrapper.find('[data-test="bucket-section-completed"]').exists()
    ).toBe(true);
    await wrapper.get('[data-test="reopen-task-4"]').trigger('click');
    expect(onReopen).toHaveBeenCalledWith(expect.anything(), 4);
  });

  it('refreshes tasks when BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION is emitted', async () => {
    const onFetch = vi.fn().mockResolvedValue({});
    const store = buildStore({ onFetch });

    const wrapper = mount(SalesTasksIndex, {
      global: {
        plugins: [store],
        stubs: { RouterLink: RouterLinkStub },
      },
    });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledTimes(1);

    emitter.emit(BUS_EVENTS.SALES_TASK_DUE_NOTIFICATION, { id: 55 });
    await flushPromises();

    expect(onFetch).toHaveBeenCalledTimes(2);
    wrapper.unmount();
  });
});
