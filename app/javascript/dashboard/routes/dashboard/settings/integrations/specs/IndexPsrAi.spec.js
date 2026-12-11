import { mount } from '@vue/test-utils';
import { describe, expect, it, vi } from 'vitest';
import { createI18n } from 'vue-i18n';
import enPsrAi from 'dashboard/i18n/locale/en/psrAi.json';
import ptBrPsrAi from 'dashboard/i18n/locale/pt_BR/psrAi.json';
import IntegrationsIndex from '../Index.vue';

const mockDispatch = vi.fn();

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch: mockDispatch }),
  useStoreGetters: () => ({
    'integrations/getUIFlags': { value: { isFetching: false } },
    'integrations/getAppIntegrations': { value: [] },
  }),
}));

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ accountId: { value: 1 } }),
}));

vi.mock('shared/composables/useBranding', () => ({
  useBranding: () => ({ replaceInstallationName: value => value }),
}));

vi.mock('vue-router', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useRouter: () => ({ push: vi.fn() }),
  };
});

vi.mock('dashboard/modules/command-bar/composables/usePageCommands', () => ({
  usePageCommands: vi.fn(),
  recordCommands: vi.fn(),
}));

describe('Integrations Index PSR AI card', () => {
  it('renders the PSR AI providers card and matches AI search terms', async () => {
    const i18n = createI18n({
      legacy: false,
      locale: 'pt_BR',
      fallbackLocale: 'en',
      messages: {
        en: {
          ...enPsrAi,
          VIARI: { TITLE: 'Viari' },
          INTEGRATION_SETTINGS: {
            HEADER: 'Integrations',
            DESCRIPTION: 'Desc',
            LEARN_MORE: 'Learn more',
            SEARCH_PLACEHOLDER: 'Search',
            LOADING: 'Loading',
            NO_RESULTS: 'No results',
          },
          INTEGRATION_APPS: { CONFIGURE: 'Configure' },
        },
        pt_BR: {
          ...ptBrPsrAi,
          VIARI: { TITLE: 'Viari' },
          INTEGRATION_SETTINGS: {
            HEADER: 'Integrações',
            DESCRIPTION: 'Desc',
            LEARN_MORE: 'Saiba mais',
            SEARCH_PLACEHOLDER: 'Buscar',
            LOADING: 'Carregando',
            NO_RESULTS: 'Sem resultados',
          },
          INTEGRATION_APPS: { CONFIGURE: 'Configurar' },
        },
      },
    });

    const wrapper = mount(IntegrationsIndex, {
      global: {
        plugins: [i18n],
        stubs: {
          SettingsLayout: {
            template: '<div><slot name="header" /><slot name="body" /></div>',
          },
          BaseSettingsHeader: {
            props: ['searchQuery'],
            emits: ['update:searchQuery'],
            template:
              '<input data-testid="search" :value="searchQuery" @input="$emit(\'update:searchQuery\', $event.target.value)" />',
          },
          IntegrationItem: true,
          'router-link': {
            props: ['to'],
            template: '<a><slot /></a>',
          },
        },
      },
    });

    expect(
      wrapper.find('[data-testid="psr-ai-integration-card"]').exists()
    ).toBe(true);
    expect(wrapper.text()).toContain('Provedores de IA (PSR)');

    await wrapper.get('[data-testid="search"]').setValue('openrouter');
    expect(
      wrapper.find('[data-testid="psr-ai-integration-card"]').exists()
    ).toBe(true);

    await wrapper.get('[data-testid="search"]').setValue('nonexistent-xyz');
    expect(
      wrapper.find('[data-testid="psr-ai-integration-card"]').exists()
    ).toBe(false);
    expect(wrapper.text()).toContain('Sem resultados');
  });
});
