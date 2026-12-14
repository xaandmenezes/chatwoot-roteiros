import { flushPromises, mount } from '@vue/test-utils';
import { beforeEach, afterEach, describe, expect, it, vi } from 'vitest';
import { createI18n } from 'vue-i18n';
import enPsrAi from 'dashboard/i18n/locale/en/psrAi.json';
import ptBrPsrAi from 'dashboard/i18n/locale/pt_BR/psrAi.json';
import PsrAiSettings from '../PsrAiSettings.vue';

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({
    accountId: { value: 7 },
  }),
}));

const createI18nPlugin = (locale = 'pt_BR') =>
  createI18n({
    legacy: false,
    locale,
    fallbackLocale: 'en',
    messages: {
      en: {
        ...enPsrAi,
        INTEGRATION_SETTINGS: { HEADER: 'Integrations' },
        SWITCH: { TOGGLE: 'Toggle' },
      },
      pt_BR: {
        ...ptBrPsrAi,
        INTEGRATION_SETTINGS: { HEADER: 'Integrações' },
        SWITCH: { TOGGLE: 'Alternar' },
      },
    },
  });

const mountSettings = (locale = 'pt_BR') =>
  mount(PsrAiSettings, {
    global: {
      plugins: [createI18nPlugin(locale)],
      stubs: {
        SettingsLayout: {
          template: '<div><slot name="header" /><slot name="body" /></div>',
        },
        BaseSettingsHeader: {
          props: ['title', 'description'],
          template:
            '<header><h1>{{ title }}</h1><p>{{ description }}</p></header>',
        },
      },
    },
  });

const BASE_RESPONSE = {
  providers: [
    {
      id: '11111111-1111-4111-8111-111111111111',
      name: 'OpenAI Principal',
      provider_type: 'openai',
      base_url: 'https://api.openai.com/v1',
      default_model: 'gpt-4.1-mini',
      enabled: true,
      has_api_key: true,
    },
  ],
  unreadable_provider_ids: [],
  routing: {
    composer: {
      provider_id: '11111111-1111-4111-8111-111111111111',
      model: '',
      fallback_provider_id: '',
      fallback_model: '',
    },
    travel_dates: {
      provider_id: '',
      model: '',
      fallback_provider_id: '',
      fallback_model: '',
    },
    copilot: {
      provider_id: '',
      model: '',
      fallback_provider_id: '',
      fallback_model: '',
    },
    recap: {
      provider_id: '',
      model: '',
      fallback_provider_id: '',
      fallback_model: '',
    },
  },
  features: ['composer', 'travel_dates', 'copilot', 'recap'],
  provider_types: ['openai_compatible', 'openai', 'gemini', 'anthropic'],
  default_base_urls: {
    openai_compatible: '',
    openai: 'https://api.openai.com/v1',
    gemini: 'https://generativelanguage.googleapis.com/v1beta',
    anthropic: 'https://api.anthropic.com',
  },
  automation: {
    auto_travel_dates_enabled: false,
    auto_recap_enabled: false,
    recap_daily_account_limit: 150,
  },
};

describe('PsrAiSettings', () => {
  const axiosMock = {
    get: vi.fn(),
    patch: vi.fn(),
    post: vi.fn(),
  };

  beforeEach(() => {
    axiosMock.get.mockReset();
    axiosMock.patch.mockReset();
    axiosMock.post.mockReset();
    window.axios = axiosMock;
  });

  afterEach(() => {
    delete window.axios;
  });

  it('loads saved providers, adds a second custom provider, configures fallback routing, and saves', async () => {
    axiosMock.get.mockResolvedValue({ data: BASE_RESPONSE });
    axiosMock.patch.mockImplementation(async (_url, payload) => ({
      data: {
        ...BASE_RESPONSE,
        providers: payload.providers.map(p => ({
          ...p,
          has_api_key: true,
        })),
        routing: payload.routing,
      },
    }));

    const wrapper = mountSettings('pt_BR');
    await flushPromises();

    expect(wrapper.text()).toContain('Provedores de IA (PSR)');
    expect(wrapper.findAll('[data-testid="provider-card"]')).toHaveLength(1);
    expect(wrapper.text()).toContain('Chave salva');

    await wrapper.get('[data-testid="add-provider-button"]').trigger('click');
    const cards = wrapper.findAll('[data-testid="provider-card"]');
    expect(cards).toHaveLength(2);

    const secondCard = cards[1];
    await secondCard
      .get('[data-testid="provider-name-input"]')
      .setValue('OpenRouter Backup');
    await secondCard
      .get('[data-testid="provider-url-input"]')
      .setValue('https://openrouter.ai/api/v1');
    await secondCard
      .get('[data-testid="provider-model-input"]')
      .setValue('google/gemini-2.5-flash');
    await secondCard
      .get('[data-testid="provider-key-input"]')
      .setValue('sk-or-secret');

    const fallbackSelect = wrapper.get(
      '[data-testid="routing-composer-fallback"]'
    );
    const fallbackOptions = fallbackSelect.findAll('option');
    expect(fallbackOptions).toHaveLength(3);
    const secondProviderId = fallbackOptions[2].element.value;
    await fallbackSelect.setValue(secondProviderId);

    await wrapper.get('form').trigger('submit');
    await flushPromises();

    expect(axiosMock.patch).toHaveBeenCalledTimes(1);
    const [, sentPayload] = axiosMock.patch.mock.calls[0];
    expect(sentPayload.providers).toHaveLength(2);
    expect(sentPayload.providers[0].api_key).toBe('');
    expect(sentPayload.providers[1]).toMatchObject({
      name: 'OpenRouter Backup',
      provider_type: 'openai_compatible',
      base_url: 'https://openrouter.ai/api/v1',
      default_model: 'google/gemini-2.5-flash',
      api_key: 'sk-or-secret',
    });
    expect(sentPayload.routing.composer.fallback_provider_id).toBe(
      secondProviderId
    );
    expect(wrapper.get('[data-testid="psr-ai-status"]').text()).toBe(
      ptBrPsrAi.PSR_AI.SAVED
    );
  });

  it('auto-fills default base URL when changing protocol from empty and tests connection', async () => {
    axiosMock.get.mockResolvedValue({
      data: { ...BASE_RESPONSE, providers: [] },
    });
    axiosMock.post.mockResolvedValue({
      data: {
        ok: true,
        latency_ms: 315,
        model: 'gemini-2.5-flash',
        provider_type: 'gemini',
      },
    });

    const wrapper = mountSettings('pt_BR');
    await flushPromises();

    await wrapper.get('[data-testid="add-provider-button"]').trigger('click');
    const card = wrapper.get('[data-testid="provider-card"]');

    await card.get('[data-testid="provider-type-select"]').setValue('gemini');
    expect(card.get('[data-testid="provider-url-input"]').element.value).toBe(
      'https://generativelanguage.googleapis.com/v1beta'
    );

    await card
      .get('[data-testid="provider-model-input"]')
      .setValue('gemini-2.5-flash');
    await card
      .get('[data-testid="provider-key-input"]')
      .setValue('gm-test-key');

    await card.get('[data-testid="test-provider-button"]').trigger('click');
    await flushPromises();

    expect(axiosMock.post).toHaveBeenCalledWith(
      expect.stringContaining('integrations/psr_ai_settings/test_connection'),
      expect.objectContaining({
        provider_type: 'gemini',
        base_url: 'https://generativelanguage.googleapis.com/v1beta',
        default_model: 'gemini-2.5-flash',
        api_key: 'gm-test-key',
      })
    );
    expect(card.get('[data-testid="provider-test-status"]').text()).toContain(
      '315 ms'
    );
  });

  it('clears routing references when removing a routed provider', async () => {
    axiosMock.get.mockResolvedValue({ data: BASE_RESPONSE });

    const wrapper = mountSettings('en');
    await flushPromises();

    expect(
      wrapper.get('[data-testid="routing-composer-primary"]').element.value
    ).toBe('11111111-1111-4111-8111-111111111111');

    await wrapper
      .get('[data-testid="remove-provider-button"]')
      .trigger('click');

    expect(wrapper.findAll('[data-testid="provider-card"]')).toHaveLength(0);
    expect(
      wrapper.get('[data-testid="routing-composer-primary"]').element.value
    ).toBe('');
  });

  it('allows selecting the same provider as fallback with a distinct model hint', async () => {
    axiosMock.get.mockResolvedValue({ data: BASE_RESPONSE });

    const wrapper = mountSettings('pt_BR');
    await flushPromises();

    const fallbackSelect = wrapper.get(
      '[data-testid="routing-composer-fallback"]'
    );
    await fallbackSelect.setValue('11111111-1111-4111-8111-111111111111');

    const hint = wrapper.get(
      '[data-testid="routing-composer-same-provider-hint"]'
    );
    expect(hint.text()).toBe(ptBrPsrAi.PSR_AI.SAME_PROVIDER_FALLBACK_HINT);
    expect(hint.classes()).toContain('text-n-amber-11');

    await wrapper
      .get('[data-testid="routing-composer-fallback-model"]')
      .setValue('gpt-4.1');

    expect(hint.classes()).toContain('text-n-slate-11');
  });

  it('shows inactive warning for fallback provider and unreadable providers alert', async () => {
    axiosMock.get.mockResolvedValue({
      data: {
        ...BASE_RESPONSE,
        providers: [
          ...BASE_RESPONSE.providers,
          {
            id: '22222222-2222-4222-8222-222222222222',
            name: 'Backup Inativo',
            provider_type: 'openai_compatible',
            base_url: 'https://openrouter.ai/api/v1',
            default_model: 'google/gemini-2.5-flash',
            enabled: false,
            has_api_key: true,
          },
        ],
        unreadable_provider_ids: ['33333333-3333-4333-8333-333333333333'],
        routing: {
          ...BASE_RESPONSE.routing,
          composer: {
            provider_id: '11111111-1111-4111-8111-111111111111',
            model: '',
            fallback_provider_id: '22222222-2222-4222-8222-222222222222',
            fallback_model: '',
          },
        },
      },
    });

    const wrapper = mountSettings('en');
    await flushPromises();

    expect(
      wrapper.get('[data-testid="unreadable-providers-alert"]').text()
    ).toContain('1 saved AI provider(s) could not be decrypted.');
    expect(
      wrapper
        .get('[data-testid="routing-composer-fallback-inactive-warning"]')
        .text()
    ).toBe(enPsrAi.PSR_AI.INACTIVE_PROVIDER_WARNING);
    expect(
      wrapper
        .findAll('[data-testid="provider-model-input"]')[0]
        .attributes('placeholder')
    ).toContain('gpt-4.1-mini');
  });

  it('loads auto_travel_dates_enabled toggle in travel_dates card, defaults to false, and saves updates in pt_BR and en', async () => {
    const responseWithoutAutomation = { ...BASE_RESPONSE };
    delete responseWithoutAutomation.automation;

    axiosMock.get.mockResolvedValue({ data: responseWithoutAutomation });
    axiosMock.patch.mockImplementation(async (_url, payload) => ({
      data: {
        ...BASE_RESPONSE,
        automation: payload.automation,
      },
    }));

    const ptWrapper = mountSettings('pt_BR');
    await flushPromises();

    const travelDatesCard = ptWrapper.get(
      '[data-testid="routing-travel_dates"]'
    );
    expect(travelDatesCard.text()).toContain('Automações');
    expect(travelDatesCard.text()).toContain(
      'Extração automática de datas de viagem'
    );
    expect(travelDatesCard.text()).toContain('filtro heurístico de custo zero');
    expect(travelDatesCard.text()).toContain('Viari');

    const toggle = travelDatesCard.get(
      '[data-testid="auto-travel-dates-toggle"]'
    );
    expect(toggle.attributes('aria-checked')).toBe('false');

    await toggle.trigger('click');
    expect(toggle.attributes('aria-checked')).toBe('true');

    await ptWrapper.get('form').trigger('submit');
    await flushPromises();

    expect(axiosMock.patch).toHaveBeenCalledTimes(1);
    const [, sentPayload] = axiosMock.patch.mock.calls[0];
    expect(sentPayload.automation).toEqual({
      auto_travel_dates_enabled: true,
      auto_recap_enabled: false,
      recap_daily_account_limit: 150,
    });

    axiosMock.get.mockResolvedValue({
      data: {
        ...BASE_RESPONSE,
        automation: {
          auto_travel_dates_enabled: true,
          auto_recap_enabled: false,
          recap_daily_account_limit: 150,
        },
      },
    });
    const enWrapper = mountSettings('en');
    await flushPromises();

    const enCard = enWrapper.get('[data-testid="routing-travel_dates"]');
    expect(enCard.text()).toContain('Automations');
    expect(enCard.text()).toContain('Automatic travel dates extraction');
    expect(enCard.text()).toContain('zero-cost heuristic date filter');

    const enToggle = enCard.get('[data-testid="auto-travel-dates-toggle"]');
    expect(enToggle.attributes('aria-checked')).toBe('true');

    await enToggle.trigger('click');
    await enWrapper.get('form').trigger('submit');
    await flushPromises();

    const [, secondPayload] = axiosMock.patch.mock.calls[1];
    expect(secondPayload.automation).toEqual({
      auto_travel_dates_enabled: false,
      auto_recap_enabled: false,
      recap_daily_account_limit: 150,
    });
  });

  it('configures recap routing, auto_recap_enabled toggle, and recap_daily_account_limit in pt_BR and en', async () => {
    const responseWithoutAutomation = { ...BASE_RESPONSE };
    delete responseWithoutAutomation.automation;

    axiosMock.get.mockResolvedValue({ data: responseWithoutAutomation });
    axiosMock.patch.mockImplementation(async (_url, payload) => ({
      data: {
        ...BASE_RESPONSE,
        routing: payload.routing,
        automation: payload.automation,
      },
    }));

    const ptWrapper = mountSettings('pt_BR');
    await flushPromises();

    const composerCard = ptWrapper.get('[data-testid="routing-composer"]');
    expect(composerCard.text()).not.toContain('resumir conversa');

    const recapCard = ptWrapper.get('[data-testid="routing-recap"]');
    expect(recapCard.text()).toContain('Recap da conversa');
    expect(recapCard.text()).toContain('Recap automático de conversas');
    expect(recapCard.text()).toContain(
      'Limite diário de Recaps automáticos (conta)'
    );

    const recapToggle = recapCard.get('[data-testid="auto-recap-toggle"]');
    expect(recapToggle.attributes('aria-checked')).toBe('false');

    const limitInput = recapCard.get('[data-testid="recap-daily-limit-input"]');
    expect(limitInput.element.value).toBe('150');
    expect(limitInput.attributes('min')).toBe('1');
    expect(limitInput.attributes('max')).toBe('5000');

    await recapCard
      .get('[data-testid="routing-recap-primary"]')
      .setValue('11111111-1111-4111-8111-111111111111');
    await recapToggle.trigger('click');
    await limitInput.setValue('250');

    await ptWrapper.get('form').trigger('submit');
    await flushPromises();

    const [, sentPayload] = axiosMock.patch.mock.calls[0];
    expect(sentPayload.routing.recap.provider_id).toBe(
      '11111111-1111-4111-8111-111111111111'
    );
    expect(sentPayload.automation).toEqual({
      auto_travel_dates_enabled: false,
      auto_recap_enabled: true,
      recap_daily_account_limit: 250,
    });

    axiosMock.get.mockResolvedValue({
      data: {
        ...BASE_RESPONSE,
        automation: {
          auto_travel_dates_enabled: false,
          auto_recap_enabled: true,
          recap_daily_account_limit: 300,
        },
      },
    });
    const enWrapper = mountSettings('en');
    await flushPromises();

    expect(
      enWrapper.get('[data-testid="routing-composer"]').text()
    ).not.toContain('conversation summaries');

    const enRecapCard = enWrapper.get('[data-testid="routing-recap"]');
    expect(enRecapCard.text()).toContain('Conversation recap');
    expect(enRecapCard.text()).toContain('Automatic conversation recap');
    expect(enRecapCard.text()).toContain(
      'Daily automatic recap limit (account)'
    );
    expect(
      enRecapCard
        .get('[data-testid="auto-recap-toggle"]')
        .attributes('aria-checked')
    ).toBe('true');
    expect(
      enRecapCard.get('[data-testid="recap-daily-limit-input"]').element.value
    ).toBe('300');
  });

  it('configures provider and per-feature reasoning_effort, sends it in test_connection, and resets on provider clear', async () => {
    axiosMock.get.mockResolvedValue({
      data: {
        ...BASE_RESPONSE,
        reasoning_efforts: [
          'none',
          'minimal',
          'low',
          'medium',
          'high',
          'xhigh',
          'max',
        ],
        providers: [
          {
            ...BASE_RESPONSE.providers[0],
            default_model: 'gpt-6-luna',
            reasoning_effort: 'none',
          },
          {
            id: '22222222-2222-4222-8222-222222222222',
            name: 'Gemini Backup',
            provider_type: 'gemini',
            base_url: 'https://generativelanguage.googleapis.com/v1beta',
            default_model: 'gemini-4-hydrogen',
            reasoning_effort: 'low',
            enabled: true,
            has_api_key: true,
          },
        ],
        routing: {
          ...BASE_RESPONSE.routing,
          composer: {
            provider_id: '11111111-1111-4111-8111-111111111111',
            model: '',
            reasoning_effort: '',
            fallback_provider_id: '22222222-2222-4222-8222-222222222222',
            fallback_model: '',
            fallback_reasoning_effort: 'minimal',
          },
        },
      },
    });
    axiosMock.post.mockResolvedValue({
      data: {
        ok: true,
        latency_ms: 190,
        model: 'gpt-6-luna',
        provider_type: 'openai',
        reasoning_effort: 'none',
      },
    });
    axiosMock.patch.mockImplementation(async (_url, payload) => ({
      data: {
        ...BASE_RESPONSE,
        providers: payload.providers.map(p => ({ ...p, has_api_key: true })),
        routing: payload.routing,
      },
    }));

    const wrapper = mountSettings('pt_BR');
    await flushPromises();

    const firstCard = wrapper.findAll('[data-testid="provider-card"]')[0];
    const providerEffort = firstCard.get(
      '[data-testid="provider-reasoning-effort-select"]'
    );
    expect(providerEffort.element.value).toBe('none');

    await firstCard
      .get('[data-testid="test-provider-button"]')
      .trigger('click');
    await flushPromises();
    expect(axiosMock.post).toHaveBeenCalledWith(
      expect.stringContaining('integrations/psr_ai_settings/test_connection'),
      expect.objectContaining({ reasoning_effort: 'none' })
    );

    const primaryEffort = wrapper.get(
      '[data-testid="routing-composer-reasoning-effort"]'
    );
    const fallbackEffort = wrapper.get(
      '[data-testid="routing-composer-fallback-reasoning-effort"]'
    );
    expect(primaryEffort.element.value).toBe('');
    expect(fallbackEffort.element.value).toBe('minimal');

    await primaryEffort.setValue('low');
    await wrapper.get('form').trigger('submit');
    await flushPromises();

    const [, sentPayload] = axiosMock.patch.mock.calls[0];
    expect(sentPayload.providers[0].reasoning_effort).toBe('none');
    expect(sentPayload.routing.composer.reasoning_effort).toBe('low');
    expect(sentPayload.routing.composer.fallback_reasoning_effort).toBe(
      'minimal'
    );

    await wrapper.get('[data-testid="routing-composer-fallback"]').setValue('');
    expect(fallbackEffort.element.value).toBe('');

    await wrapper.get('[data-testid="routing-composer-primary"]').setValue('');
    expect(primaryEffort.element.value).toBe('');
  });
});
