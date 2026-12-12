import { flushPromises, mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createI18n } from 'vue-i18n';
import enPsrCopilot from 'dashboard/i18n/locale/en/psrCopilot.json';
import ptBrPsrCopilot from 'dashboard/i18n/locale/pt_BR/psrCopilot.json';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { REPLY_EDITOR_MODES } from 'dashboard/components/widgets/WootWriter/constants';
import PsrCopilotPanel from '../PsrCopilotPanel.vue';

const mocks = vi.hoisted(() => ({
  getState: vi.fn(),
  sendMessage: vi.fn(),
  deleteThread: vi.fn(),
  createPrivateNote: vi.fn(),
  applyTravelDates: vi.fn(),
  dispatch: vi.fn(),
  replyEditorMode: 'REPLY',
  alert: vi.fn(),
  emit: vi.fn(),
}));

vi.mock('dashboard/api/psrCopilot', () => ({
  default: {
    getState: mocks.getState,
    sendMessage: mocks.sendMessage,
    deleteThread: mocks.deleteThread,
    createPrivateNote: mocks.createPrivateNote,
  },
}));

vi.mock('dashboard/api/psrTravelDates', () => ({
  default: {
    apply: mocks.applyTravelDates,
  },
}));

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({
    dispatch: mocks.dispatch,
    getters: {
      get 'draftMessages/getReplyEditorMode'() {
        return mocks.replyEditorMode;
      },
    },
  }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: mocks.alert,
}));

vi.mock('shared/composables/useLocale', () => ({
  useLocale: () => ({ resolvedLocale: { value: 'pt-BR' } }),
}));

vi.mock('shared/helpers/mitt', () => ({
  emitter: {
    emit: mocks.emit,
  },
}));

const flattenKeys = (obj, prefix = '') =>
  Object.entries(obj).flatMap(([key, value]) => {
    const fullKey = prefix ? `${prefix}.${key}` : key;
    return value && typeof value === 'object' && !Array.isArray(value)
      ? flattenKeys(value, fullKey)
      : [fullKey];
  });

const createI18nPlugin = (locale = 'pt_BR') =>
  createI18n({
    legacy: false,
    locale,
    fallbackLocale: 'en',
    messages: {
      en: enPsrCopilot,
      pt_BR: ptBrPsrCopilot,
    },
  });

const mountPanel = (props = {}) =>
  mount(PsrCopilotPanel, {
    props: {
      conversationId: 88,
      contactId: 12,
      ...props,
    },
    global: {
      plugins: [createI18nPlugin('pt_BR')],
      directives: {
        'dompurify-html': (el, binding) => {
          el.innerHTML = binding.value || '';
        },
      },
      stubs: {
        Spinner: { template: '<span class="spinner" />' },
      },
    },
  });

describe('PsrCopilotPanel', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    window.sessionStorage.clear();
    mocks.replyEditorMode = REPLY_EDITOR_MODES.REPLY;
    mocks.getState.mockResolvedValue({
      data: {
        enabled: true,
        threads: [],
        context_hints: {
          contact_dates: {
            data_de_chegada: '2026-12-24',
            fim_da_viagem: '2026-12-31',
          },
          has_viari_link: true,
        },
      },
    });
  });

  it('keeps en and pt_BR translation keys in full parity', () => {
    expect(flattenKeys(ptBrPsrCopilot).sort()).toEqual(
      flattenKeys(enPsrCopilot).sort()
    );
  });

  it('loads empty state with 4 quick prompts and context badges without calling LLM', async () => {
    const wrapper = mountPanel();
    await flushPromises();

    expect(mocks.getState).toHaveBeenCalledWith(88, {
      signal: expect.any(AbortSignal),
    });
    expect(mocks.sendMessage).not.toHaveBeenCalled();
    expect(
      wrapper.find('[data-testid="psr-copilot-empty-state"]').exists()
    ).toBe(true);
    expect(
      wrapper
        .find('[data-testid="psr-copilot-quick-summarize_interests"]')
        .exists()
    ).toBe(true);
    expect(
      wrapper.find('[data-testid="psr-copilot-quick-suggest_reply"]').exists()
    ).toBe(true);
    expect(
      wrapper
        .find('[data-testid="psr-copilot-quick-extract_travel_dates"]')
        .exists()
    ).toBe(true);
    expect(
      wrapper.find('[data-testid="psr-copilot-quick-shift_handoff"]').exists()
    ).toBe(true);
    expect(wrapper.text()).toContain('Viari vinculado');
    expect(wrapper.text()).toContain('Datas salvas');
  });

  it('executes a quick prompt and supports explicit composer insert, travel dates apply, and private note save', async () => {
    mocks.sendMessage.mockResolvedValue({
      data: {
        thread: {
          id: 'thread-1',
          title: 'Resumir conversa e interesses',
          messages: [
            {
              id: 'm1',
              role: 'user',
              content: 'Resumir conversa e interesses',
              actions: {},
              metadata: {},
            },
            {
              id: 'm2',
              role: 'assistant',
              content: 'Cliente quer passeio para **Trancoso**.',
              actions: {
                suggested_reply:
                  'Olá! Temos opções de passeio para Trancoso nas suas datas.',
                private_note_draft:
                  'Resumo interno: casal interessado em Trancoso.',
                travel_dates: {
                  data_de_chegada: '2026-12-24',
                  fim_da_viagem: '2026-12-31',
                  existing: {
                    data_de_chegada: '2026-12-20',
                    fim_da_viagem: null,
                  },
                  conflict: true,
                  evidence: 'Áudio confirmando 24/12 a 31/12',
                  interests: ['Trancoso', 'Casal'],
                },
              },
              metadata: {
                provider_name: 'OpenRouter PSR',
                model: 'openai/gpt-6-luna',
                context_sources: {
                  audio_transcripts: 2,
                  viari_linked: true,
                },
              },
            },
          ],
        },
      },
    });
    mocks.applyTravelDates.mockResolvedValue({
      data: {
        status: 'applied',
        custom_attributes: {
          data_de_chegada: '2026-12-24T12:00:00.000Z',
          fim_da_viagem: '2026-12-31T12:00:00.000Z',
        },
      },
    });
    mocks.createPrivateNote.mockResolvedValue({
      data: { status: 'created', message: { id: 99, private: true } },
    });

    const wrapper = mountPanel();
    await flushPromises();

    await wrapper
      .find('[data-testid="psr-copilot-input"]')
      .setValue('Rascunho em andamento');

    await wrapper
      .find('[data-testid="psr-copilot-quick-summarize_interests"]')
      .trigger('click');
    await flushPromises();

    expect(mocks.sendMessage).toHaveBeenCalledWith(
      88,
      { quick_action: 'summarize_interests' },
      { signal: expect.any(AbortSignal) }
    );
    expect(
      wrapper.find('[data-testid="psr-copilot-input"]').element.value
    ).toBe('Rascunho em andamento');

    await wrapper.find('form').trigger('submit');
    await flushPromises();
    expect(mocks.sendMessage).toHaveBeenLastCalledWith(
      88,
      { thread_id: 'thread-1', message: 'Rascunho em andamento' },
      { signal: expect.any(AbortSignal) }
    );
    expect(
      wrapper.find('[data-testid="psr-copilot-input"]').element.value
    ).toBe('');
    expect(wrapper.text()).toContain('2 áudio(s) transcrito(s) lido(s)');
    expect(wrapper.text()).toContain('Contexto Viari usado');

    await wrapper
      .find('[data-testid="psr-copilot-insert-reply-btn"]')
      .trigger('click');
    await flushPromises();
    expect(mocks.dispatch).not.toHaveBeenCalledWith(
      'draftMessages/setReplyEditorMode',
      expect.anything()
    );
    expect(mocks.emit).toHaveBeenCalledWith(
      BUS_EVENTS.INSERT_INTO_RICH_EDITOR,
      'Olá! Temos opções de passeio para Trancoso nas suas datas.'
    );

    await wrapper
      .find('[data-testid="psr-copilot-apply-dates-btn"]')
      .trigger('click');
    await flushPromises();
    expect(mocks.applyTravelDates).toHaveBeenCalledWith(88, {
      data_de_chegada: '2026-12-24',
      fim_da_viagem: '2026-12-31',
      evidence: 'Áudio confirmando 24/12 a 31/12',
      interests: ['Trancoso', 'Casal'],
    });
    expect(mocks.dispatch).toHaveBeenCalledWith('contacts/setContact', {
      id: 12,
      custom_attributes: {
        data_de_chegada: '2026-12-24T12:00:00.000Z',
        fim_da_viagem: '2026-12-31T12:00:00.000Z',
      },
    });

    await wrapper
      .find('[data-testid="psr-copilot-save-note-btn"]')
      .trigger('click');
    await flushPromises();
    expect(mocks.createPrivateNote).toHaveBeenCalledWith(
      88,
      'Resumo interno: casal interessado em Trancoso.'
    );
  });

  it('switches from Private Note to Reply mode before inserting suggested reply and persists done actions across remounts', async () => {
    mocks.replyEditorMode = REPLY_EDITOR_MODES.NOTE;
    const thread = {
      id: 'thread-2',
      title: 'Extrair datas da viagem',
      messages: [
        {
          id: 'm-incoherent',
          role: 'assistant',
          content: 'Nova data de chegada identificada.',
          actions: {
            suggested_reply: 'Confirmamos chegada dia 24/12?',
            private_note_draft: 'Nota de conferência.',
            travel_dates: {
              data_de_chegada: '2026-12-24',
              existing: {
                data_de_chegada: null,
                fim_da_viagem: '2026-12-20',
              },
              conflict: true,
              incoherent_with_existing: true,
              evidence: 'Chegada alterada para 24/12',
              interests: ['Caraíva'],
            },
          },
          metadata: {},
        },
      ],
    };
    mocks.getState.mockResolvedValue({
      data: {
        enabled: true,
        threads: [thread],
        context_hints: { contact_dates: {}, has_viari_link: false },
      },
    });
    mocks.applyTravelDates.mockResolvedValue({
      data: {
        status: 'applied',
        custom_attributes: { data_de_chegada: '2026-12-24T12:00:00.000Z' },
      },
    });
    mocks.createPrivateNote.mockResolvedValue({
      data: { status: 'created', message: { id: 101, private: true } },
    });

    const wrapper = mountPanel();
    await flushPromises();

    expect(
      wrapper
        .find('[data-testid="psr-copilot-travel-dates-incoherent-hint"]')
        .exists()
    ).toBe(true);

    await wrapper
      .find('[data-testid="psr-copilot-insert-reply-btn"]')
      .trigger('click');
    await flushPromises();

    expect(mocks.dispatch).toHaveBeenCalledWith(
      'draftMessages/setReplyEditorMode',
      { mode: REPLY_EDITOR_MODES.REPLY }
    );
    expect(mocks.emit).toHaveBeenCalledWith(
      BUS_EVENTS.INSERT_INTO_RICH_EDITOR,
      'Confirmamos chegada dia 24/12?'
    );
    expect(mocks.alert).toHaveBeenCalledWith(
      ptBrPsrCopilot.PSR_COPILOT.ACTIONS.INSERTED_SWITCHED_TO_REPLY_TOAST
    );

    await wrapper
      .find('[data-testid="psr-copilot-apply-dates-btn"]')
      .trigger('click');
    await flushPromises();
    expect(mocks.applyTravelDates).toHaveBeenCalledWith(88, {
      data_de_chegada: '2026-12-24',
      clear_conflicting: true,
      evidence: 'Chegada alterada para 24/12',
      interests: ['Caraíva'],
    });

    await wrapper
      .find('[data-testid="psr-copilot-save-note-btn"]')
      .trigger('click');
    await flushPromises();

    wrapper.unmount();

    const remounted = mountPanel();
    await flushPromises();
    expect(
      remounted.find('[data-testid="psr-copilot-apply-dates-btn"]').attributes()
        .disabled
    ).toBeDefined();
    expect(
      remounted.find('[data-testid="psr-copilot-save-note-btn"]').attributes()
        .disabled
    ).toBeDefined();
  });

  it('requires inline confirmation before deleting the active thread', async () => {
    mocks.getState.mockResolvedValue({
      data: {
        enabled: true,
        threads: [
          {
            id: 'thread-old',
            title: 'Conversa anterior',
            messages: [{ id: 'm1', role: 'user', content: 'Oi', actions: {} }],
          },
        ],
        context_hints: { contact_dates: {}, has_viari_link: false },
      },
    });
    mocks.deleteThread.mockResolvedValue({ data: { status: 'deleted' } });

    const wrapper = mountPanel();
    await flushPromises();

    await wrapper
      .find('[data-testid="psr-copilot-delete-thread-btn"]')
      .trigger('click');
    expect(mocks.deleteThread).not.toHaveBeenCalled();

    await wrapper
      .find('[data-testid="psr-copilot-cancel-delete-thread-btn"]')
      .trigger('click');
    expect(mocks.deleteThread).not.toHaveBeenCalled();

    await wrapper
      .find('[data-testid="psr-copilot-delete-thread-btn"]')
      .trigger('click');
    await wrapper
      .find('[data-testid="psr-copilot-confirm-delete-thread-btn"]')
      .trigger('click');
    await flushPromises();

    expect(mocks.deleteThread).toHaveBeenCalledWith(88, 'thread-old');
    expect(
      wrapper.find('[data-testid="psr-copilot-empty-state"]').exists()
    ).toBe(true);
  });

  it('aborts in-flight requests on conversation switch or unmount and ignores canceled errors', async () => {
    const signals = [];
    mocks.getState.mockImplementation((_conversationId, { signal }) => {
      signals.push(signal);
      return new Promise((_resolve, reject) => {
        signal.addEventListener('abort', () => {
          const err = new Error('canceled');
          err.code = 'ERR_CANCELED';
          reject(err);
        });
      });
    });

    const wrapper = mountPanel({ conversationId: 88 });
    expect(signals).toHaveLength(1);
    expect(signals[0].aborted).toBe(false);

    await wrapper.setProps({ conversationId: 89 });
    await flushPromises();

    expect(signals[0].aborted).toBe(true);
    expect(signals).toHaveLength(2);
    expect(wrapper.find('[data-testid="psr-copilot-error"]').exists()).toBe(
      false
    );

    wrapper.unmount();
    expect(signals[1].aborted).toBe(true);
  });

  it('shows configuration guidance when no Copilot provider is configured', async () => {
    mocks.getState.mockResolvedValue({
      data: {
        enabled: false,
        threads: [],
        context_hints: { contact_dates: {}, has_viari_link: false },
      },
    });

    const wrapper = mountPanel();
    await flushPromises();

    expect(
      wrapper.find('[data-testid="psr-copilot-not-configured"]').exists()
    ).toBe(true);
    expect(wrapper.find('[data-testid="psr-copilot-input"]').exists()).toBe(
      false
    );
  });
});
