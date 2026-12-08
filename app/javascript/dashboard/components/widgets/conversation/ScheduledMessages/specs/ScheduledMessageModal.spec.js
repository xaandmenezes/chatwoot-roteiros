import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { describe, it, expect, beforeEach, afterEach, vi } from 'vitest';
import ScheduledMessageModal from '../ScheduledMessageModal.vue';
import { INBOX_TYPES } from 'dashboard/helper/inbox';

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

const APPROVED_TEMPLATE = {
  id: 'tpl-1',
  name: 'passeio_confirmacao',
  language: 'pt_BR',
  category: 'UTILITY',
  status: 'APPROVED',
  namespace: 'ns-1',
  components: [
    {
      type: 'BODY',
      text: 'Olá {{1}}, seu passeio está confirmado!',
    },
  ],
};

const buildModalStore = ({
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
  inbox = { id: 5, channel_type: INBOX_TYPES.API },
  templates = [],
  onCreateSingle = vi.fn().mockResolvedValue({ id: 101 }),
  onUpdateSingle = vi.fn().mockResolvedValue({ id: 101 }),
  onCreateRecurring = vi.fn().mockResolvedValue({ id: 201 }),
  onUpdateRecurring = vi.fn().mockResolvedValue({ id: 201 }),
} = {}) =>
  createStore({
    modules: {
      scheduledMessages: {
        namespaced: true,
        state: () => ({
          records: {},
          metaByConversation: meta ? { 42: meta } : {},
          uiFlags: {},
        }),
        getters: {
          getMetaByConversation: s => id => s.metaByConversation[id] || {},
        },
        actions: {
          get: vi.fn().mockResolvedValue({ payload: [], meta }),
          create: onCreateSingle,
          update: onUpdateSingle,
        },
      },
      recurringScheduledMessages: {
        namespaced: true,
        state: () => ({
          records: {},
          metaByConversation: meta ? { 42: meta } : {},
          uiFlags: {},
        }),
        getters: {
          getMetaByConversation: s => id => s.metaByConversation[id] || {},
        },
        actions: {
          create: onCreateRecurring,
          update: onUpdateRecurring,
        },
      },
      inboxes: {
        namespaced: true,
        getters: {
          getInbox: () => () => inbox,
          getWhatsAppTemplates: () => () => templates,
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

const mountModal = ({ props = {}, storeOptions = {} } = {}) => {
  const store = buildModalStore(storeOptions);
  const wrapper = mount(ScheduledMessageModal, {
    props: {
      show: true,
      conversationId: 42,
      inboxId: 5,
      ...props,
    },
    global: {
      plugins: [store],
      stubs: { Dialog: DialogStub, Icon: true },
    },
  });
  return { wrapper, store };
};

describe('ScheduledMessageModal', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    // 2026-12-03T15:00:00Z => 2026-12-03 12:00 in America/Sao_Paulo (-03:00)
    vi.setSystemTime(new Date('2026-12-03T15:00:00Z'));
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.clearAllMocks();
  });

  it('hides approved template option when approved_templates is false (API/Ryze channel), defaults hold_on_reply to true, and displays account timezone', async () => {
    const { wrapper } = mountModal({
      storeOptions: {
        meta: {
          timezone: 'America/Sao_Paulo',
          capabilities: {
            free_message: true,
            recurrence: true,
            approved_templates: false,
            transport: 'ryze_api',
            approved_templates_count: 0,
          },
        },
        inbox: { id: 5, channel_type: INBOX_TYPES.API },
        templates: [APPROVED_TEMPLATE],
      },
    });
    await flushPromises();

    expect(
      wrapper.get('[data-test="account-timezone-badge"]').text()
    ).toContain('America/Sao_Paulo');
    expect(wrapper.find('[data-test="message-mode-switcher"]').exists()).toBe(
      false
    );
    expect(
      wrapper.find('[data-test="approved-template-select"]').exists()
    ).toBe(false);
    expect(
      wrapper.get('[data-test="free-only-capability-note"]').text()
    ).toContain('ryze_api');

    const holdCheckbox = wrapper.get('input[type="checkbox"]');
    expect(holdCheckbox.element.checked).toBe(true);
  });

  it('shows approved template selector when approved_templates is true and submits rendered content + template_params', async () => {
    const onCreateSingle = vi.fn().mockResolvedValue({ id: 55 });

    const { wrapper } = mountModal({
      storeOptions: {
        meta: {
          timezone: 'America/Sao_Paulo',
          capabilities: {
            free_message: true,
            recurrence: true,
            approved_templates: true,
            transport: 'whatsapp_cloud',
            approved_templates_count: 1,
          },
        },
        inbox: { id: 5, channel_type: INBOX_TYPES.WHATSAPP },
        templates: [APPROVED_TEMPLATE],
        onCreateSingle,
      },
    });
    await flushPromises();

    expect(wrapper.find('[data-test="message-mode-switcher"]').exists()).toBe(
      true
    );

    await wrapper.get('[data-test="mode-template"]').trigger('click');
    const select = wrapper.get('[data-test="approved-template-select"]');
    expect(select.text()).toContain('passeio_confirmacao (pt_BR)');

    await wrapper
      .get('[data-test="template-body-var-1"] input')
      .setValue('Vinicius');
    await wrapper
      .get('[data-test="shortcut-tomorrow_morning"]')
      .trigger('click');
    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onCreateSingle).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      timezone: 'America/Sao_Paulo',
      hold_on_reply: true,
      scheduled_at: '2026-12-04T12:00:00.000Z',
      content: 'Olá Vinicius, seu passeio está confirmado!',
      template_params: {
        name: 'passeio_confirmacao',
        language: 'pt_BR',
        category: 'UTILITY',
        namespace: 'ns-1',
        processed_params: {
          body: { 1: 'Vinicius' },
        },
      },
    });
  });

  it('validates scheduled_at in the account timezone and blocks past times', async () => {
    const onCreateSingle = vi.fn().mockResolvedValue({ id: 56 });
    const { wrapper } = mountModal({
      props: { initialContent: 'Mensagem agendada' },
      storeOptions: { onCreateSingle },
    });
    await flushPromises();

    // 11:30 in Sao Paulo (-03:00) is 14:30Z, which is 30m in the past from 15:00Z
    await wrapper.get('[data-test="scheduled-at-input"]').trigger('click');
    await wrapper.get('[data-test="schedule-time-input"]').setValue('11:30');
    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onCreateSingle).not.toHaveBeenCalled();
    expect(wrapper.get('[data-test="scheduled-form-error"]').text()).toContain(
      'SCHEDULED_MESSAGES.FORM.ERRORS.PAST_DATETIME:{"timezone":"America/Sao_Paulo"}'
    );

    // 12:30 in Sao Paulo (-03:00) is 15:30Z -> valid future time
    await wrapper.get('[data-test="time-slot-12:30"]').trigger('click');
    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onCreateSingle).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      timezone: 'America/Sao_Paulo',
      hold_on_reply: true,
      scheduled_at: '2026-12-03T15:30:00.000Z',
      content: 'Mensagem agendada',
    });
  });

  it('creates recurring scheduled message with recurrence_rule payload', async () => {
    const onCreateRecurring = vi.fn().mockResolvedValue({ id: 88 });
    const { wrapper } = mountModal({
      props: { initialContent: 'Lembrete recorrente' },
      storeOptions: { onCreateRecurring },
    });
    await flushPromises();

    await wrapper.get('[data-test="recurrence-toggle"]').trigger('click');
    await wrapper.get('[data-test="recurrence-frequency"]').setValue('weekly');
    await wrapper.get('[data-test="recurrence-interval"]').setValue('2');
    await wrapper
      .get('[data-test="recurrence-end-after_count"]')
      .setValue('after_count');
    await wrapper
      .get('[data-test="recurrence-end-after_count"]')
      .trigger('change');
    await wrapper.get('[data-test="recurrence-end-count"]').setValue('4');
    await wrapper.get('[data-test="shortcut-next_monday"]').trigger('click');

    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onCreateRecurring).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      timezone: 'America/Sao_Paulo',
      hold_on_reply: true,
      scheduled_at: '2026-12-07T12:00:00.000Z',
      content: 'Lembrete recorrente',
      recurrence_rule: {
        frequency: 'weekly',
        interval: 2,
        week_days: [4],
        end_type: 'after_count',
        end_count: 4,
      },
    });
  });

  it('pre-fills existing scheduled message when editing and dispatches update', async () => {
    const onUpdateSingle = vi.fn().mockResolvedValue({ id: 9 });
    const { wrapper } = mountModal({
      props: {
        scheduledMessage: {
          id: 9,
          status: 'held',
          content: 'Mensagem suspensa',
          hold_on_reply: false,
          scheduled_at: Date.UTC(2026, 11, 3, 14, 0, 0) / 1000, // 11:00 Sao Paulo
          timezone: 'America/Sao_Paulo',
        },
      },
      storeOptions: { onUpdateSingle },
    });
    await flushPromises();

    expect(wrapper.get('textarea').element.value).toBe('Mensagem suspensa');
    expect(wrapper.get('input[type="checkbox"]').element.checked).toBe(false);
    expect(wrapper.get('[data-test="scheduled-at-input"]').text()).toContain(
      '03/12/2026'
    );
    expect(wrapper.get('[data-test="scheduled-at-input"]').text()).toContain(
      '11:00'
    );

    await wrapper.get('[data-test="shortcut-in_1_hour"]').trigger('click');
    await wrapper.get('textarea').setValue('Mensagem reagendada');
    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onUpdateSingle).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 9,
      timezone: 'America/Sao_Paulo',
      hold_on_reply: false,
      scheduled_at: '2026-12-03T16:00:00.000Z',
      content: 'Mensagem reagendada',
    });
  });

  it('includes attached file when scheduling free message and supports editing a recurring series', async () => {
    const onCreateSingle = vi.fn().mockResolvedValue({ id: 77 });
    const { wrapper } = mountModal({
      props: { initialContent: 'Segue PDF' },
      storeOptions: { onCreateSingle },
    });
    await flushPromises();

    const file = new File(['%PDF'], 'catalogo.pdf', {
      type: 'application/pdf',
    });
    const fileInput = wrapper.get('[data-test="scheduled-attachment-input"]');
    Object.defineProperty(fileInput.element, 'files', {
      configurable: true,
      value: [file],
    });
    await fileInput.trigger('change');
    await wrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onCreateSingle).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        conversationId: 42,
        content: 'Segue PDF',
        attachment: file,
        hold_on_reply: true,
      })
    );

    const onUpdateRecurring = vi.fn().mockResolvedValue({ id: 33 });
    const { wrapper: recurringWrapper } = mountModal({
      props: {
        recurringScheduledMessage: {
          id: 33,
          status: 'active',
          content: 'Check-in mensal',
          hold_on_reply: true,
          timezone: 'America/Sao_Paulo',
          recurrence_rule: {
            frequency: 'monthly',
            interval: 1,
            monthly_type: 'day_of_month',
            end_type: 'never',
          },
          pending_scheduled_message: {
            id: 301,
            scheduled_at: Date.UTC(2026, 11, 10, 12, 0, 0) / 1000,
          },
        },
      },
      storeOptions: { onUpdateRecurring },
    });
    await flushPromises();

    await recurringWrapper
      .get('textarea')
      .setValue('Check-in mensal atualizado');
    await recurringWrapper
      .get('[data-test="submit-scheduled-message"]')
      .trigger('click');
    await flushPromises();

    expect(onUpdateRecurring).toHaveBeenCalledWith(expect.anything(), {
      conversationId: 42,
      id: 33,
      timezone: 'America/Sao_Paulo',
      hold_on_reply: true,
      scheduled_at: '2026-12-10T12:00:00.000Z',
      content: 'Check-in mensal atualizado',
      recurrence_rule: {
        frequency: 'monthly',
        interval: 1,
        monthly_type: 'day_of_month',
        end_type: 'never',
      },
    });
  });
});
