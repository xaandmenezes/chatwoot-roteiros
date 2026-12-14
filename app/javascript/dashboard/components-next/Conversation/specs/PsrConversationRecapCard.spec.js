import { mount } from '@vue/test-utils';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { ref } from 'vue';
import { createI18n } from 'vue-i18n';
import enPsrRecap from 'dashboard/i18n/locale/en/psrRecap.json';
import ptBrPsrRecap from 'dashboard/i18n/locale/pt_BR/psrRecap.json';
import PsrConversationRecapCard from '../PsrConversationRecapCard.vue';

const testState = vi.hoisted(() => ({
  currentAccount: null,
  uiSettings: null,
  updateUISettings: null,
  selectedChat: null,
  recaps: null,
  fetching: null,
  refreshing: null,
  dispatch: null,
}));

vi.mock('dashboard/composables/useAccount', async () => {
  const { ref: createRef } = await import('vue');
  testState.currentAccount = createRef({
    id: 1,
    psr_ai_recap_enabled: true,
  });
  return {
    useAccount: () => ({
      currentAccount: testState.currentAccount,
    }),
  };
});

vi.mock('dashboard/composables/useUISettings', async () => {
  const { ref: createRef } = await import('vue');
  testState.uiSettings = createRef({});
  testState.updateUISettings = vi.fn(next => {
    testState.uiSettings.value = { ...testState.uiSettings.value, ...next };
  });
  return {
    useUISettings: () => ({
      uiSettings: testState.uiSettings,
      updateUISettings: testState.updateUISettings,
    }),
  };
});

vi.mock('dashboard/composables/store', async () => {
  const { computed: createComputed, ref: createRef } = await import('vue');
  testState.selectedChat = createRef({
    id: 71,
    meta: { sender: { id: 10, identifier: '5573999999999@s.whatsapp.net' } },
  });
  testState.recaps = createRef({});
  testState.fetching = createRef({});
  testState.refreshing = createRef({});
  testState.dispatch = vi.fn(() => Promise.resolve());

  return {
    useStore: () => ({
      dispatch: testState.dispatch,
    }),
    useMapGetter: key => {
      if (key === 'getSelectedChat') return testState.selectedChat;
      if (key === 'psrRecap/getRecap') {
        return createComputed(
          () => conversationId =>
            testState.recaps.value[String(conversationId)] || null
        );
      }
      if (key === 'psrRecap/isFetching') {
        return createComputed(
          () => conversationId =>
            Boolean(testState.fetching.value[String(conversationId)])
        );
      }
      if (key === 'psrRecap/isRefreshing') {
        return createComputed(
          () => conversationId =>
            Boolean(testState.refreshing.value[String(conversationId)])
        );
      }
      return ref(null);
    },
  };
});

const createI18nPlugin = (locale = 'pt_BR') =>
  createI18n({
    legacy: false,
    locale,
    fallbackLocale: 'en',
    messages: {
      en: enPsrRecap,
      pt_BR: ptBrPsrRecap,
    },
  });

const mountCard = (props = {}, locale = 'pt_BR') =>
  mount(PsrConversationRecapCard, {
    props: {
      conversationId: 71,
      contact: { id: 10, identifier: '5573999999999@s.whatsapp.net' },
      ...props,
    },
    global: {
      plugins: [createI18nPlugin(locale)],
      stubs: {
        NextButton: {
          props: ['label', 'disabled'],
          emits: ['click'],
          template:
            '<button type="button" :disabled="disabled" @click="$emit(\'click\')">{{ label }}</button>',
        },
      },
    },
  });

describe('PsrConversationRecapCard', () => {
  let wrapper;

  const renderCard = (props = {}, locale = 'pt_BR') => {
    wrapper = mountCard(props, locale);
    return wrapper;
  };

  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-12-13T22:14:00Z'));
    testState.currentAccount.value = { id: 1, psr_ai_recap_enabled: true };
    testState.uiSettings.value = {};
    testState.updateUISettings.mockClear();
    testState.selectedChat.value = {
      id: 71,
      meta: { sender: { id: 10, identifier: '5573999999999@s.whatsapp.net' } },
    };
    testState.recaps.value = {};
    testState.fetching.value = {};
    testState.refreshing.value = {};
    testState.dispatch.mockReset();
    testState.dispatch.mockResolvedValue({});
  });

  afterEach(() => {
    wrapper?.unmount();
    wrapper = null;
    vi.useRealTimers();
  });

  it('does not render or fetch when recap is not configured on the account', () => {
    testState.currentAccount.value = { id: 1, psr_ai_recap_enabled: false };

    renderCard();

    expect(
      wrapper.find('[data-testid="psr-conversation-recap-card"]').exists()
    ).toBe(false);
    expect(testState.dispatch).not.toHaveBeenCalled();
  });

  it('does not render or fetch for WhatsApp group conversations', () => {
    renderCard({
      contact: { id: 11, identifier: '120363000111@g.us' },
    });

    expect(
      wrapper.find('[data-testid="psr-conversation-recap-card"]').exists()
    ).toBe(false);
    expect(testState.dispatch).not.toHaveBeenCalled();
  });

  it('renders open by default, displays summary with freshness, and toggles collapse via uiSettings', async () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text:
          'Cliente busca passeio de Recife de Fora em janeiro para 2 adultos.',
        status: 'idle',
        generated_at: '2026-12-13T22:10:00Z',
      },
    };

    renderCard();

    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/fetch', 71);
    expect(wrapper.get('[data-testid="psr-recap-summary"]').text()).toBe(
      'Cliente busca passeio de Recife de Fora em janeiro para 2 adultos.'
    );
    expect(wrapper.get('[data-testid="psr-recap-freshness"]').text()).toBe(
      'há 4 min'
    );
    expect(
      wrapper.get('[data-testid="psr-recap-chevron-button"] span').classes()
    ).not.toContain('rotate-180');

    await wrapper
      .get('[data-testid="psr-recap-chevron-button"]')
      .trigger('click');

    expect(testState.updateUISettings).toHaveBeenCalledWith({
      is_psr_recap_open: false,
    });
    expect(wrapper.find('[data-testid="psr-recap-body"]').exists()).toBe(false);
    expect(
      wrapper.get('[data-testid="psr-recap-chevron-button"] span').classes()
    ).toContain('rotate-180');
  });

  it('keeps showing existing summary while updating and disables refresh button', () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text: 'Resumo já existente enquanto atualiza.',
        status: 'updating',
        generated_at: '2026-12-13T22:10:00Z',
      },
    };

    renderCard({}, 'en');

    expect(wrapper.get('[data-testid="psr-recap-summary"]').text()).toBe(
      'Resumo já existente enquanto atualiza.'
    );
    expect(
      wrapper.get('[data-testid="psr-recap-updating-badge"]').text()
    ).toContain('Updating…');
    expect(
      wrapper
        .get('[data-testid="psr-recap-refresh-button"]')
        .attributes('disabled')
    ).toBeDefined();
  });

  it('renders generating copy when updating with no existing summary', () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text: null,
        status: 'updating',
      },
    };

    renderCard();

    expect(wrapper.get('[data-testid="psr-recap-generating"]').text()).toBe(
      'Gerando resumo da conversa…'
    );
  });

  it('renders error state with retry button when failed without summary', async () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text: null,
        status: 'failed',
      },
    };

    renderCard();

    expect(wrapper.get('[data-testid="psr-recap-error"]').text()).toContain(
      'Não foi possível gerar o resumo agora.'
    );
    await wrapper
      .get('[data-testid="psr-recap-retry-button"]')
      .trigger('click');

    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/refresh', 71);
  });

  it('renders on-demand empty state and triggers refresh when Generate summary is clicked', async () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text: null,
        status: 'idle',
      },
    };

    renderCard();

    expect(wrapper.get('[data-testid="psr-recap-empty"]').text()).toContain(
      'Resumo sob demanda para esta conversa.'
    );
    await wrapper
      .get('[data-testid="psr-recap-generate-button"]')
      .trigger('click');

    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/refresh', 71);
  });

  it('refetches when conversationId changes and refreshes on icon click', async () => {
    testState.recaps.value = {
      71: {
        conversation_id: 71,
        summary_text: 'Resumo 71',
        status: 'idle',
      },
    };

    renderCard();
    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/fetch', 71);

    await wrapper
      .get('[data-testid="psr-recap-refresh-button"]')
      .trigger('click');
    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/refresh', 71);

    await wrapper.setProps({ conversationId: 72 });
    expect(testState.dispatch).toHaveBeenCalledWith('psrRecap/fetch', 72);
  });
});
