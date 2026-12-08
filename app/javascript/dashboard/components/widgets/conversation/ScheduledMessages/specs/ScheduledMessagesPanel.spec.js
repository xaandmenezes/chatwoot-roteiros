import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { describe, it, expect, beforeEach, vi } from 'vitest';
import ScheduledMessagesPanel from '../ScheduledMessagesPanel.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, params) => (params ? `${key}:${JSON.stringify(params)}` : key),
    locale: { value: 'pt_BR' },
  }),
}));

const DialogStub = {
  name: 'Dialog',
  props: ['title', 'disableClose', 'overflowYAuto', 'width'],
  emits: ['close'],
  methods: {
    open() {},
    close() {
      this.$emit('close');
    },
  },
  template: `
    <section data-test="dialog-stub">
      <h3>{{ title }}</h3>
      <slot />
      <slot name="footer" />
    </section>
  `,
};

const createTestStore = ({
  scheduled = [],
  recurring = [],
  meta = {
    timezone: 'America/Sao_Paulo',
    capabilities: {
      free_message: true,
      recurrence: true,
      approved_templates: false,
      transport: 'ryze_api',
      approved_templates_count: 0,
    },
  },
  onGetScheduled = vi.fn().mockResolvedValue({ payload: scheduled, meta }),
  onGetRecurring = vi.fn().mockResolvedValue({ payload: recurring, meta }),
  onRetry = vi.fn().mockResolvedValue({}),
  onCancelScheduled = vi.fn().mockResolvedValue({}),
  onDeleteScheduled = vi.fn().mockResolvedValue({}),
  onCancelRecurring = vi.fn().mockResolvedValue({}),
  onDeleteRecurring = vi.fn().mockResolvedValue({}),
} = {}) =>
  createStore({
    modules: {
      scheduledMessages: {
        namespaced: true,
        state: () => ({
          records: { 42: scheduled },
          metaByConversation: { 42: meta },
          uiFlags: {
            isFetching: false,
            isCreating: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
        getters: {
          getScheduledMessages: s => id =>
            [...(s.records[id] || [])].sort(
              (a, b) => (a.scheduled_at || 0) - (b.scheduled_at || 0)
            ),
          getMetaByConversation: s => id => s.metaByConversation[id] || {},
          getUIFlags: s => s.uiFlags,
        },
        actions: {
          get: onGetScheduled,
          retry: onRetry,
          cancel: onCancelScheduled,
          delete: onDeleteScheduled,
        },
      },
      recurringScheduledMessages: {
        namespaced: true,
        state: () => ({
          records: { 42: recurring },
          metaByConversation: { 42: meta },
          uiFlags: {
            isFetching: false,
            isCreating: false,
            isUpdating: false,
            isDeleting: false,
          },
        }),
        getters: {
          getRecurringScheduledMessages: s => id => s.records[id] || [],
          getMetaByConversation: s => id => s.metaByConversation[id] || {},
          getUIFlags: s => s.uiFlags,
        },
        actions: {
          get: onGetRecurring,
          cancel: onCancelRecurring,
          delete: onDeleteRecurring,
        },
      },
      inboxes: {
        namespaced: true,
        getters: {
          getInbox: () => () => ({ id: 5, channel_type: 'Channel::Api' }),
          getWhatsAppTemplates: () => () => [],
        },
      },
    },
    getters: {
      getCurrentAccountId: () => 1,
      getCurrentAccount: () => ({
        id: 1,
        reporting_timezone: 'America/Sao_Paulo',
      }),
    },
  });

const mountPanel = (options = {}) => {
  const store = createTestStore(options);
  const wrapper = mount(ScheduledMessagesPanel, {
    props: { conversationId: 42, inboxId: 5 },
    global: {
      plugins: [store],
      stubs: { Dialog: DialogStub, Icon: true, Spinner: true },
    },
  });
  return { wrapper, store };
};

describe('ScheduledMessagesPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('fetches scheduled and recurring messages, displays timezone, and shows empty state', async () => {
    const onGetScheduled = vi.fn().mockResolvedValue({ payload: [] });
    const onGetRecurring = vi.fn().mockResolvedValue({ payload: [] });

    const { wrapper } = mountPanel({ onGetScheduled, onGetRecurring });
    await flushPromises();

    expect(onGetScheduled).toHaveBeenCalledWith(expect.anything(), 42);
    expect(onGetRecurring).toHaveBeenCalledWith(expect.anything(), 42);
    expect(wrapper.get('[data-test="panel-timezone"]').text()).toContain(
      'America/Sao_Paulo'
    );
    expect(
      wrapper.get('[data-test="scheduled-messages-empty"]').text()
    ).toContain('SCHEDULED_MESSAGES.PANEL.EMPTY');
  });

  it('renders scheduled statuses, failure_reason + retry, held reason + reschedule/cancel, and recurring cancellation reason', async () => {
    const onRetry = vi.fn().mockResolvedValue({});
    const onCancelScheduled = vi.fn().mockResolvedValue({});
    const onDeleteScheduled = vi.fn().mockResolvedValue({});
    const onCancelRecurring = vi.fn().mockResolvedValue({});

    const scheduled = [
      {
        id: 1,
        conversation_id: 42,
        status: 'pending',
        content: 'Lembrete do passeio',
        scheduled_at: Date.UTC(2026, 11, 5, 12, 0, 0) / 1000,
        timezone: 'America/Sao_Paulo',
        recurring_scheduled_message_id: 10,
        template_params: { name: 'tour_reminder', language: 'pt_BR' },
      },
      {
        id: 2,
        conversation_id: 42,
        status: 'held',
        status_reason: 'customer_replied',
        content: 'Follow-up automático',
        scheduled_at: Date.UTC(2026, 11, 5, 13, 0, 0) / 1000,
        timezone: 'America/Sao_Paulo',
      },
      {
        id: 3,
        conversation_id: 42,
        status: 'failed',
        failure_reason: 'Gateway timeout 504',
        content: 'Envio que falhou',
        scheduled_at: Date.UTC(2026, 11, 5, 14, 0, 0) / 1000,
        timezone: 'America/Sao_Paulo',
      },
      {
        id: 4,
        conversation_id: 42,
        status: 'cancelled',
        content: 'Cancelado manualmente',
        scheduled_at: Date.UTC(2026, 11, 5, 15, 0, 0) / 1000,
        timezone: 'America/Sao_Paulo',
      },
    ];

    const recurring = [
      {
        id: 10,
        conversation_id: 42,
        status: 'active',
        content: 'Bom dia semanal',
        recurrence_description: 'Toda segunda-feira às 09:00',
        occurrences_sent: 3,
        timezone: 'America/Sao_Paulo',
        pending_scheduled_message: scheduled[0],
      },
      {
        id: 11,
        conversation_id: 42,
        status: 'cancelled',
        cancellation_reason: 'customer_replied',
        content: 'Série cancelada',
        recurrence_description: 'Diariamente',
        occurrences_sent: 1,
        timezone: 'America/Sao_Paulo',
      },
    ];

    const { wrapper } = mountPanel({
      scheduled,
      recurring,
      onRetry,
      onCancelScheduled,
      onDeleteScheduled,
      onCancelRecurring,
    });
    await flushPromises();

    // Recurrences
    const recurringSection = wrapper.get(
      '[data-test="recurring-messages-section"]'
    );
    expect(recurringSection.text()).toContain('Toda segunda-feira às 09:00');
    expect(recurringSection.text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.OCCURRENCES_SENT:{"count":3}'
    );
    expect(
      wrapper.get('[data-test="recurring-cancellation-reason"]').text()
    ).toContain('SCHEDULED_MESSAGES.REASONS.CUSTOMER_REPLIED_RECURRING');

    // Cancel active recurrence
    await wrapper.get('[data-test="cancel-recurring-10"]').trigger('click');
    expect(onCancelRecurring).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 10,
    });

    // Scheduled items statuses & indicators
    expect(wrapper.get('[data-test="scheduled-status-1"]').text()).toContain(
      'SCHEDULED_MESSAGES.STATUS.PENDING'
    );
    expect(wrapper.get('[data-test="scheduled-item-1"]').text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.RECURRING_BADGE'
    );
    expect(wrapper.get('[data-test="scheduled-item-1"]').text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.TEMPLATE_BADGE:{"name":"tour_reminder"}'
    );

    // Held message
    expect(
      wrapper.get('[data-test="scheduled-held-reason-2"]').text()
    ).toContain('SCHEDULED_MESSAGES.REASONS.CUSTOMER_REPLIED_HELD');
    expect(wrapper.get('[data-test="edit-scheduled-2"]').text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.ACTIONS.RESCHEDULE'
    );
    await wrapper.get('[data-test="cancel-scheduled-2"]').trigger('click');
    expect(onCancelScheduled).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 2,
    });

    // Failed message + retry
    expect(
      wrapper.get('[data-test="scheduled-failure-reason-3"]').text()
    ).toContain('Gateway timeout 504');
    await wrapper.get('[data-test="retry-scheduled-3"]').trigger('click');
    expect(onRetry).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 3,
    });

    // Delete cancelled message
    await wrapper.get('[data-test="delete-scheduled-4"]').trigger('click');
    expect(onDeleteScheduled).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 4,
    });
  });

  it('opens ScheduledMessageModal when clicking Schedule or Edit', async () => {
    const scheduled = [
      {
        id: 2,
        conversation_id: 42,
        status: 'held',
        content: 'Para reagendar',
        scheduled_at: Date.UTC(2026, 11, 5, 13, 0, 0) / 1000,
        timezone: 'America/Sao_Paulo',
      },
    ];
    const { wrapper } = mountPanel({ scheduled });
    await flushPromises();

    await wrapper.get('[data-test="open-schedule-modal"]').trigger('click');
    expect(wrapper.find('[data-test="dialog-stub"]').exists()).toBe(true);
    expect(wrapper.get('[data-test="dialog-stub"] h3').text()).toBe(
      'SCHEDULED_MESSAGES.FORM.CREATE_TITLE'
    );

    await wrapper.get('[data-test="edit-scheduled-2"]').trigger('click');
    expect(wrapper.get('[data-test="dialog-stub"] h3').text()).toBe(
      'SCHEDULED_MESSAGES.FORM.RESCHEDULE_TITLE'
    );
  });

  it('renders processing, sent, and draft status badges and retries failed panel loads', async () => {
    const onGetScheduled = vi
      .fn()
      .mockRejectedValueOnce(new Error('Network error'))
      .mockResolvedValueOnce({ payload: [] });
    const onGetRecurring = vi.fn().mockResolvedValue({ payload: [] });

    const { wrapper } = mountPanel({
      onGetScheduled,
      onGetRecurring,
      scheduled: [],
    });
    await flushPromises();

    expect(wrapper.text()).toContain('SCHEDULED_MESSAGES.PANEL.LOAD_ERROR');
    await wrapper.find('button').trigger('click');
    // Retry button is inside Banner; click the Banner action button
    const retryLoadBtn = wrapper
      .findAll('button')
      .find(b => b.text().includes('SCHEDULED_MESSAGES.PANEL.RETRY_LOAD'));
    await retryLoadBtn.trigger('click');
    await flushPromises();
    expect(onGetScheduled).toHaveBeenCalledTimes(2);

    const { wrapper: statusWrapper } = mountPanel({
      scheduled: [
        {
          id: 21,
          conversation_id: 42,
          status: 'processing',
          content: 'Enviando',
          scheduled_at: 1000,
        },
        {
          id: 22,
          conversation_id: 42,
          status: 'sent',
          content: 'Enviada',
          scheduled_at: 2000,
        },
        {
          id: 23,
          conversation_id: 42,
          status: 'draft',
          content: 'Rascunho',
          scheduled_at: 3000,
        },
      ],
    });
    await flushPromises();

    expect(
      statusWrapper.get('[data-test="scheduled-status-21"]').text()
    ).toContain('SCHEDULED_MESSAGES.STATUS.PROCESSING');
    expect(
      statusWrapper.get('[data-test="scheduled-status-22"]').text()
    ).toContain('SCHEDULED_MESSAGES.STATUS.SENT');
    expect(
      statusWrapper.get('[data-test="scheduled-status-23"]').text()
    ).toContain('SCHEDULED_MESSAGES.STATUS.DRAFT');
  });

  it('displays the agent who scheduled each single and recurring message when author is present', async () => {
    const { wrapper } = mountPanel({
      recurring: [
        {
          id: 50,
          conversation_id: 42,
          status: 'active',
          content: 'Lembrete semanal',
          recurrence_description: 'Toda segunda às 09:00',
          occurrences_sent: 1,
          author: { id: 7, name: 'Vinicius Freire', available_name: 'Vini' },
        },
      ],
      scheduled: [
        {
          id: 51,
          conversation_id: 42,
          status: 'pending',
          content: 'Envio agendado',
          scheduled_at: 1796738040,
          author: { id: 8, name: 'Ana Paula' },
        },
        {
          id: 52,
          conversation_id: 42,
          status: 'sent',
          content: 'Sem autor',
          scheduled_at: 1796738040,
          author: null,
        },
      ],
    });
    await flushPromises();

    expect(wrapper.get('[data-test="recurring-author-50"]').text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.SCHEDULED_BY:{"name":"Vini"}'
    );
    expect(wrapper.get('[data-test="scheduled-author-51"]').text()).toContain(
      'SCHEDULED_MESSAGES.PANEL.SCHEDULED_BY:{"name":"Ana Paula"}'
    );
    expect(wrapper.find('[data-test="scheduled-author-52"]').exists()).toBe(
      false
    );
  });
});
