import { flushPromises, mount } from '@vue/test-utils';
import { beforeEach, describe, expect, it, vi } from 'vitest';
import { createI18n } from 'vue-i18n';
import enPsrCopilot from 'dashboard/i18n/locale/en/psrCopilot.json';
import ptBrPsrCopilot from 'dashboard/i18n/locale/pt_BR/psrCopilot.json';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import PsrCopilotPanel from '../PsrCopilotPanel.vue';

const mocks = vi.hoisted(() => ({
  getState: vi.fn(),
  sendMessage: vi.fn(),
  deleteThread: vi.fn(),
  createPrivateNote: vi.fn(),
  applyTravelDates: vi.fn(),
  dispatch: vi.fn(),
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
  useStore: () => ({ dispatch: mocks.dispatch }),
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

    expect(mocks.getState).toHaveBeenCalledWith(88);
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
      .find('[data-testid="psr-copilot-quick-summarize_interests"]')
      .trigger('click');
    await flushPromises();

    expect(mocks.sendMessage).toHaveBeenCalledWith(88, {
      message: 'Resumir conversa e interesses',
      quick_action: 'summarize_interests',
    });
    expect(wrapper.text()).toContain('2 áudio(s) transcrito(s) lido(s)');
    expect(wrapper.text()).toContain('Contexto Viari usado');

    await wrapper
      .find('[data-testid="psr-copilot-insert-reply-btn"]')
      .trigger('click');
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

  it('deletes the active thread cleanly', async () => {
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
    await flushPromises();

    expect(mocks.deleteThread).toHaveBeenCalledWith(88, 'thread-old');
    expect(
      wrapper.find('[data-testid="psr-copilot-empty-state"]').exists()
    ).toBe(true);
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
