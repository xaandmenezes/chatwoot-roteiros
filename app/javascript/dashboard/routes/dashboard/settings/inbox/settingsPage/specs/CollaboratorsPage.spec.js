import { describe, it, expect, vi, beforeEach } from 'vitest';
import { mount, flushPromises } from '@vue/test-utils';
import { createStore } from 'vuex';
import CollaboratorsPage from '../CollaboratorsPage.vue';

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: { accountId: '1' } }),
  useRouter: () => ({ push: vi.fn() }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('dashboard/composables/useConfig', () => ({
  useConfig: () => ({ isEnterprise: false, enterprisePlanName: 'community' }),
}));

vi.mock('dashboard/composables/useAccount', () => ({
  useAccount: () => ({ isOnChatwootCloud: { value: false } }),
}));

describe('CollaboratorsPage team visibility controls', () => {
  let updateInboxSpy;
  let store;

  beforeEach(() => {
    updateInboxSpy = vi.fn().mockResolvedValue({});
    store = createStore({
      modules: {
        agents: {
          namespaced: true,
          getters: { getAgents: () => [] },
        },
        teams: {
          namespaced: true,
          getters: {
            getTeams: () => [
              { id: 1, name: 'atendimento' },
              { id: 2, name: 'pós venda' },
            ],
          },
          actions: { get: vi.fn() },
        },
        inboxMembers: {
          namespaced: true,
          actions: {
            get: vi.fn().mockResolvedValue({ data: { payload: [] } }),
            create: vi.fn().mockResolvedValue({}),
          },
        },
        inboxes: {
          namespaced: true,
          actions: { updateInbox: updateInboxSpy },
        },
        accounts: {
          namespaced: true,
          getters: {
            isFeatureEnabledonAccount: () => () => false,
          },
        },
      },
    });
  });

  const mountComponent = (inboxOverrides = {}) =>
    mount(CollaboratorsPage, {
      props: {
        inbox: {
          id: 2,
          enable_auto_assignment: true,
          default_team_id: null,
          restrict_visibility_by_team: false,
          ...inboxOverrides,
        },
      },
      global: {
        plugins: [store],
        mocks: { $t: key => key },
        stubs: {
          SettingsFieldSection: {
            template: '<div><slot /><slot name="extra" /></div>',
          },
          SettingsAccordion: { template: '<div><slot /></div>' },
          SettingsToggleSection: {
            props: ['modelValue', 'header'],
            emits: ['update:modelValue'],
            template:
              '<button :data-toggle-header="header" @click="$emit(\'update:modelValue\', !modelValue)"><slot name="editor" /></button>',
          },
          NextButton: { template: '<button />' },
          TagInput: { template: '<div />' },
          DropdownMenu: { template: '<div />' },
          Icon: { template: '<span />' },
          'woot-modal': { template: '<div />' },
          'woot-input': { template: '<input />' },
        },
      },
    });

  it('updates default_team_id when selecting an intake team', async () => {
    const wrapper = mountComponent();
    await flushPromises();

    const select = wrapper.find('[data-testid="inbox-default-team-select"]');
    await select.setValue('1');
    await flushPromises();

    expect(updateInboxSpy).toHaveBeenCalledWith(expect.anything(), {
      id: 2,
      formData: false,
      default_team_id: 1,
    });
  });

  it('updates restrict_visibility_by_team when toggling team visibility', async () => {
    const wrapper = mountComponent();
    await flushPromises();

    const toggle = wrapper.find(
      '[data-toggle-header="INBOX_MGMT.SETTINGS_POPUP.RESTRICT_VISIBILITY_BY_TEAM"]'
    );
    await toggle.trigger('click');
    await flushPromises();

    expect(updateInboxSpy).toHaveBeenCalledWith(expect.anything(), {
      id: 2,
      formData: false,
      restrict_visibility_by_team: true,
    });
  });
});
