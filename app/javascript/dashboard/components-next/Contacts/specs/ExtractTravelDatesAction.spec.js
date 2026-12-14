import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import ExtractTravelDatesAction from '../ExtractTravelDatesAction.vue';
import psrTravelDatesAPI from 'dashboard/api/psrTravelDates';
import { useAlert } from 'dashboard/composables';

const i18n = withFullI18n('pt_BR');

vi.mock('dashboard/api/psrTravelDates', () => ({
  default: {
    extract: vi.fn(),
    apply: vi.fn(),
    dismissPending: vi.fn(),
  },
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const PENDING_RESCHEDULE_SUGGESTION = {
  status: 'suggestion',
  source: 'auto_reschedule',
  conflict: true,
  incoherent_with_existing: false,
  conflicts: {
    data_de_chegada: { existing: '2027-01-01', incoming: '2027-02-10' },
  },
  extracted: {
    data_de_chegada: '2027-02-10',
    fim_da_viagem: '2027-02-15',
  },
  existing: {
    data_de_chegada: '2027-01-01',
    fim_da_viagem: '2027-01-06',
  },
  confidence: 'high',
  evidence: 'Cliente remarcou para 10/02 a 15/02',
  interests: ['Trancoso'],
  created_at: '2026-12-13T22:00:00Z',
};

const mountComponent = ({
  conversationId = 42,
  contact = { id: 7, name: 'Maria', custom_attributes: {} },
  conversations = [],
  selectedChat = null,
  dispatch = vi.fn(),
  commit = vi.fn(),
} = {}) => {
  const store = createStore({
    state: () => ({
      allConversations: conversations,
      selectedChat,
    }),
    getters: {
      getConversationById: state => id =>
        state.allConversations.find(c => Number(c.id) === Number(id)),
      getSelectedChat: state => state.selectedChat || {},
    },
    modules: {
      contacts: {
        namespaced: true,
        actions: {
          setContact: vi.fn(),
        },
      },
    },
  });
  store.dispatch = dispatch;
  store.commit = commit;

  return mount(ExtractTravelDatesAction, {
    props: {
      conversationId,
      contact,
    },
    global: {
      plugins: [store],
      stubs: {
        NextButton: false,
      },
    },
  });
};

describe('ExtractTravelDatesAction', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    i18n.global.locale.value = 'pt_BR';
  });

  it('renders compact extract button in pt_BR and en', () => {
    const ptWrapper = mountComponent();
    expect(
      ptWrapper.find('[data-testid="extract-travel-dates-btn"]').text()
    ).toContain('Extrair datas com IA');

    i18n.global.locale.value = 'en';
    const enWrapper = mountComponent();
    expect(
      enWrapper.find('[data-testid="extract-travel-dates-btn"]').text()
    ).toContain('Extract dates with AI');
  });

  it('auto-applies high-confidence dates, updates contact store, shows interests, and alerts', async () => {
    const dispatch = vi.fn();
    const customAttributes = {
      data_de_chegada: '2026-12-24T12:00:00.000Z',
      fim_da_viagem: '2026-12-31T12:00:00.000Z',
    };
    psrTravelDatesAPI.extract.mockResolvedValue({
      data: {
        status: 'applied',
        conflict: false,
        unchanged: false,
        interests: ['Trancoso', 'Casal'],
        custom_attributes: customAttributes,
      },
    });

    const wrapper = mountComponent({ dispatch });
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(psrTravelDatesAPI.extract).toHaveBeenCalledWith(42, {
      signal: expect.any(AbortSignal),
    });
    expect(dispatch).toHaveBeenCalledWith('contacts/setContact', {
      id: 7,
      custom_attributes: customAttributes,
    });
    expect(useAlert).toHaveBeenCalledWith(
      'Datas de viagem atualizadas no contato.'
    );
    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').text()
    ).toContain('Datas de viagem salvas no contato.');
    expect(
      wrapper.find('[data-testid="travel-dates-interests"]').text()
    ).toContain('Trancoso');
    expect(
      wrapper.find('[data-testid="travel-dates-interests"]').text()
    ).toContain('Casal');
  });

  it('shows 1-click confirmation card on conflict and applies dates when clicking Aplicar', async () => {
    const dispatch = vi.fn();
    const updatedAttrs = {
      data_de_chegada: '2026-12-24T12:00:00.000Z',
      fim_da_viagem: '2026-12-31T12:00:00.000Z',
    };
    psrTravelDatesAPI.extract.mockResolvedValue({
      data: {
        status: 'suggestion',
        conflict: true,
        confidence: 'high',
        extracted: {
          data_de_chegada: '2026-12-24',
          fim_da_viagem: '2026-12-31',
        },
        existing: {
          data_de_chegada: '2026-12-20',
          fim_da_viagem: null,
        },
        evidence: 'Cliente remarcou para 24/12 a 31/12',
        interests: ['Arraial'],
      },
    });
    psrTravelDatesAPI.apply.mockResolvedValue({
      data: {
        status: 'applied',
        custom_attributes: updatedAttrs,
      },
    });

    const wrapper = mountComponent({ dispatch });
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    const card = wrapper.find('[data-testid="travel-dates-suggestion-card"]');
    expect(card.exists()).toBe(true);
    expect(card.text()).toContain('Datas diferentes do contato salvo');
    expect(card.text()).toContain('20/12/2026');
    expect(card.text()).toContain('24/12/2026');
    expect(card.text()).toContain('31/12/2026');
    expect(
      wrapper.find('[data-testid="travel-dates-evidence"]').text()
    ).toContain('Cliente remarcou para 24/12 a 31/12');

    await wrapper
      .find('[data-testid="apply-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(psrTravelDatesAPI.apply).toHaveBeenCalledWith(
      42,
      {
        data_de_chegada: '2026-12-24',
        fim_da_viagem: '2026-12-31',
        evidence: 'Cliente remarcou para 24/12 a 31/12',
        interests: ['Arraial'],
      },
      { signal: expect.any(AbortSignal) }
    );
    expect(dispatch).toHaveBeenCalledWith('contacts/setContact', {
      id: 7,
      custom_attributes: updatedAttrs,
    });
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(false);
  });

  it('dismisses suggestion card when clicking Ignorar', async () => {
    psrTravelDatesAPI.extract.mockResolvedValue({
      data: {
        status: 'suggestion',
        conflict: false,
        confidence: 'medium',
        extracted: {
          data_de_chegada: '2026-12-24',
          fim_da_viagem: null,
        },
        existing: {},
        evidence: 'Mencionou sexta que vem',
        interests: [],
      },
    });

    const wrapper = mountComponent();
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(true);

    await wrapper
      .find('[data-testid="dismiss-travel-dates-btn"]')
      .trigger('click');
    expect(psrTravelDatesAPI.dismissPending).not.toHaveBeenCalled();
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(false);
  });

  it('shows not-found notice while preserving detected interests', async () => {
    psrTravelDatesAPI.extract.mockResolvedValue({
      data: {
        status: 'not_found',
        interests: ['Recife de Fora'],
      },
    });

    const wrapper = mountComponent();
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').text()
    ).toContain('Nenhuma data exata de viagem foi encontrada nesta conversa.');
    expect(
      wrapper.find('[data-testid="travel-dates-interests"]').text()
    ).toContain('Recife de Fora');
  });

  it('shows not-configured notice on 422 not_configured error and resets when conversation changes', async () => {
    psrTravelDatesAPI.extract.mockRejectedValue({
      response: { status: 422, data: { error: 'not_configured' } },
    });

    const wrapper = mountComponent();
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').text()
    ).toContain('Provedor de IA não configurado');

    await wrapper.setProps({ conversationId: 99 });
    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').exists()
    ).toBe(false);
  });

  it('shows incoherent conflict hint and sends clear_conflicting: true when applying', async () => {
    const dispatch = vi.fn();
    const updatedAttrs = {
      fim_da_viagem: '2026-12-20T12:00:00.000Z',
    };
    psrTravelDatesAPI.extract.mockResolvedValue({
      data: {
        status: 'suggestion',
        conflict: true,
        incoherent_with_existing: true,
        confidence: 'high',
        extracted: {
          data_de_chegada: null,
          fim_da_viagem: '2026-12-20',
        },
        existing: {
          data_de_chegada: '2026-12-24',
          fim_da_viagem: null,
        },
        evidence: 'Cliente volta dia 20/12',
        interests: [],
      },
    });
    psrTravelDatesAPI.apply.mockResolvedValue({
      data: {
        status: 'applied',
        custom_attributes: updatedAttrs,
      },
    });

    const wrapper = mountComponent({ dispatch });
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    const card = wrapper.find('[data-testid="travel-dates-suggestion-card"]');
    expect(card.text()).toContain(
      'Esta data entra em conflito com a outra data salva. Ao aplicar, a data salva conflitante será removida.'
    );

    await wrapper
      .find('[data-testid="apply-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(psrTravelDatesAPI.apply).toHaveBeenCalledWith(
      42,
      {
        fim_da_viagem: '2026-12-20',
        clear_conflicting: true,
        evidence: 'Cliente volta dia 20/12',
        interests: [],
      },
      { signal: expect.any(AbortSignal) }
    );
    expect(dispatch).toHaveBeenCalledWith('contacts/setContact', {
      id: 7,
      custom_attributes: updatedAttrs,
    });
  });

  it('aborts in-flight extract request when conversation changes and ignores cancellation errors', async () => {
    let capturedSignal = null;
    psrTravelDatesAPI.extract.mockImplementation(
      (_id, { signal }) =>
        new Promise((_resolve, reject) => {
          capturedSignal = signal;
          signal.addEventListener('abort', () => {
            const error = new Error('canceled');
            error.code = 'ERR_CANCELED';
            reject(error);
          });
        })
    );

    const wrapper = mountComponent();
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');

    expect(capturedSignal).toBeInstanceOf(AbortSignal);
    expect(capturedSignal.aborted).toBe(false);

    await wrapper.setProps({ conversationId: 99 });
    await flushPromises();

    expect(capturedSignal.aborted).toBe(true);
    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').exists()
    ).toBe(false);
  });

  it('aborts in-flight request on unmount without showing error notice', async () => {
    let capturedSignal = null;
    psrTravelDatesAPI.extract.mockImplementation(
      (_id, { signal }) =>
        new Promise((_resolve, reject) => {
          capturedSignal = signal;
          signal.addEventListener('abort', () => {
            const error = new Error('aborted');
            error.name = 'AbortError';
            reject(error);
          });
        })
    );

    const wrapper = mountComponent();
    await wrapper
      .find('[data-testid="extract-travel-dates-btn"]')
      .trigger('click');

    expect(capturedSignal.aborted).toBe(false);
    wrapper.unmount();
    await flushPromises();

    expect(capturedSignal.aborted).toBe(true);
  });

  it('auto-displays persisted auto_reschedule pending suggestion from store in pt_BR and en', () => {
    const conversation = {
      id: 42,
      additional_attributes: {
        psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
      },
    };

    const ptWrapper = mountComponent({ conversations: [conversation] });
    const ptCard = ptWrapper.find(
      '[data-testid="travel-dates-suggestion-card"]'
    );
    expect(ptCard.exists()).toBe(true);
    expect(ptCard.text()).toContain(
      'Nova data sugerida automaticamente (remarcação)'
    );
    expect(
      ptWrapper.find('[data-testid="travel-dates-auto-badge"]').text()
    ).toContain('Automática');
    expect(ptCard.text()).toContain('01/01/2027');
    expect(ptCard.text()).toContain('10/02/2027');
    expect(ptCard.text()).toContain('15/02/2027');
    expect(
      ptWrapper.find('[data-testid="travel-dates-evidence"]').text()
    ).toContain('Cliente remarcou para 10/02 a 15/02');
    expect(
      ptWrapper.find('[data-testid="travel-dates-interests"]').text()
    ).toContain('Trancoso');
    expect(
      ptWrapper.find('[data-testid="dismiss-travel-dates-btn"]').text()
    ).toContain('Dispensar');

    i18n.global.locale.value = 'en';
    const enWrapper = mountComponent({ conversations: [conversation] });
    const enCard = enWrapper.find(
      '[data-testid="travel-dates-suggestion-card"]'
    );
    expect(enCard.text()).toContain('Automatic reschedule suggestion');
    expect(
      enWrapper.find('[data-testid="travel-dates-auto-badge"]').text()
    ).toContain('Auto');
    expect(
      enWrapper.find('[data-testid="dismiss-travel-dates-btn"]').text()
    ).toContain('Dismiss');
  });

  it('falls back to getSelectedChat when getConversationById has no match', () => {
    const matchingWrapper = mountComponent({
      conversationId: 42,
      selectedChat: {
        id: 42,
        additional_attributes: {
          psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
        },
      },
    });
    expect(
      matchingWrapper
        .find('[data-testid="travel-dates-suggestion-card"]')
        .exists()
    ).toBe(true);

    const nonMatchingWrapper = mountComponent({
      conversationId: 99,
      selectedChat: {
        id: 42,
        additional_attributes: {
          psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
        },
      },
    });
    expect(
      nonMatchingWrapper
        .find('[data-testid="travel-dates-suggestion-card"]')
        .exists()
    ).toBe(false);
  });

  it('applies persisted pending suggestion, clears it in Vuex, and keeps it hidden', async () => {
    const dispatch = vi.fn();
    const commit = vi.fn();
    const conversation = {
      id: 42,
      updated_at: 1700000000,
      additional_attributes: {
        other_key: 'keep-me',
        psr_travel_dates_pending_suggestion: {
          ...PENDING_RESCHEDULE_SUGGESTION,
          incoherent_with_existing: true,
        },
      },
    };
    const updatedAttrs = {
      data_de_chegada: '2027-02-10T12:00:00.000Z',
      fim_da_viagem: '2027-02-15T12:00:00.000Z',
    };
    psrTravelDatesAPI.apply.mockResolvedValue({
      data: {
        status: 'applied',
        custom_attributes: updatedAttrs,
      },
    });

    const wrapper = mountComponent({
      conversations: [conversation],
      dispatch,
      commit,
    });

    await wrapper
      .find('[data-testid="apply-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(psrTravelDatesAPI.apply).toHaveBeenCalledWith(
      42,
      {
        data_de_chegada: '2027-02-10',
        fim_da_viagem: '2027-02-15',
        clear_conflicting: true,
        evidence: 'Cliente remarcou para 10/02 a 15/02',
        interests: ['Trancoso'],
      },
      { signal: expect.any(AbortSignal) }
    );
    expect(dispatch).toHaveBeenCalledWith('contacts/setContact', {
      id: 7,
      custom_attributes: updatedAttrs,
    });
    expect(commit).toHaveBeenCalledWith(
      'SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION',
      {
        conversationId: 42,
        suggestion: null,
      }
    );
    expect(dispatch).not.toHaveBeenCalledWith(
      'updateConversation',
      expect.anything()
    );
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(false);

    // Closing the applied notice must not resurrect the cleared pending suggestion
    await wrapper
      .find('[data-testid="travel-dates-status-notice"] button')
      .trigger('click');
    expect(psrTravelDatesAPI.dismissPending).not.toHaveBeenCalled();
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(false);
  });

  it('dismisses persisted pending suggestion via API and clears it from Vuex', async () => {
    const dispatch = vi.fn();
    const commit = vi.fn();
    const conversation = {
      id: 42,
      additional_attributes: {
        preserved: true,
        psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
      },
    };
    psrTravelDatesAPI.dismissPending.mockResolvedValue({
      data: { status: 'dismissed' },
    });

    const wrapper = mountComponent({
      conversations: [conversation],
      dispatch,
      commit,
    });

    await wrapper
      .find('[data-testid="dismiss-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(psrTravelDatesAPI.dismissPending).toHaveBeenCalledWith(42, {
      signal: expect.any(AbortSignal),
    });
    expect(commit).toHaveBeenCalledWith(
      'SET_PSR_TRAVEL_DATES_PENDING_SUGGESTION',
      {
        conversationId: 42,
        suggestion: null,
      }
    );
    expect(dispatch).not.toHaveBeenCalledWith(
      'updateConversation',
      expect.anything()
    );
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(false);
  });

  it('shows error notice and keeps persisted suggestion visible when dismissPending fails', async () => {
    const conversation = {
      id: 42,
      additional_attributes: {
        psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
      },
    };
    psrTravelDatesAPI.dismissPending.mockRejectedValue(
      new Error('network error')
    );

    const wrapper = mountComponent({ conversations: [conversation] });

    await wrapper
      .find('[data-testid="dismiss-travel-dates-btn"]')
      .trigger('click');
    await flushPromises();

    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').text()
    ).toContain('Não foi possível dispensar a sugestão de datas agora.');
    expect(
      wrapper.find('[data-testid="travel-dates-suggestion-card"]').exists()
    ).toBe(true);
  });

  it('aborts in-flight dismissPending request when conversation changes', async () => {
    let capturedSignal = null;
    psrTravelDatesAPI.dismissPending.mockImplementation(
      (_id, { signal }) =>
        new Promise((_resolve, reject) => {
          capturedSignal = signal;
          signal.addEventListener('abort', () => {
            const error = new Error('canceled');
            error.code = 'ERR_CANCELED';
            reject(error);
          });
        })
    );

    const wrapper = mountComponent({
      conversations: [
        {
          id: 42,
          additional_attributes: {
            psr_travel_dates_pending_suggestion: PENDING_RESCHEDULE_SUGGESTION,
          },
        },
      ],
    });

    await wrapper
      .find('[data-testid="dismiss-travel-dates-btn"]')
      .trigger('click');
    expect(capturedSignal).toBeInstanceOf(AbortSignal);
    expect(capturedSignal.aborted).toBe(false);

    await wrapper.setProps({ conversationId: 99 });
    await flushPromises();

    expect(capturedSignal.aborted).toBe(true);
    expect(
      wrapper.find('[data-testid="travel-dates-status-notice"]').exists()
    ).toBe(false);
  });
});
