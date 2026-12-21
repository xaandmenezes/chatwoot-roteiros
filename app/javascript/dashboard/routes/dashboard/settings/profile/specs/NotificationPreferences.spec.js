import { shallowMount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { vi } from 'vitest';
import NotificationPreferences from '../NotificationPreferences.vue';

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('dashboard/helper/pushHelper.js', () => ({
  hasPushPermissions: vi.fn(() => false),
  requestPushPermissions: vi.fn(),
  verifyServiceWorkerExistence: vi.fn(),
}));

const createVuexStore = (pushFlags = ['push_conversation_assignment']) => {
  const updateAction = vi.fn();
  const getAction = vi.fn();

  const store = createStore({
    getters: {
      getCurrentAccountId: () => 1,
      'userNotificationSettings/getSelectedPushFlags': () => pushFlags,
      'accounts/isFeatureEnabledonAccount': () => () => false,
    },
    actions: {
      'userNotificationSettings/get': getAction,
      'userNotificationSettings/update': updateAction,
    },
  });

  return { store, updateAction, getAction };
};

describe('NotificationPreferences.vue', () => {
  it('renders only push notification checkboxes without email options', () => {
    const { store } = createVuexStore();
    const wrapper = shallowMount(NotificationPreferences, {
      global: {
        plugins: [store],
        mocks: {
          $t: key => key,
        },
        stubs: {
          'fluent-icon': true,
        },
      },
    });

    const checkboxes = wrapper.findAllComponents({ name: 'CheckBox' });
    const values = checkboxes.map(cb => cb.props('value'));

    expect(values.length).toBeGreaterThan(0);
    expect(values.every(val => val.startsWith('push_'))).toBe(true);
    expect(values.some(val => val.startsWith('email_'))).toBe(false);
    expect(wrapper.text()).not.toContain(
      'PROFILE_SETTINGS.FORM.NOTIFICATIONS.EMAIL'
    );
    expect(wrapper.text()).not.toContain(
      'PROFILE_SETTINGS.FORM.EMAIL_NOTIFICATIONS_SECTION.TITLE'
    );
  });

  it('always sends an empty selectedEmailFlags array when updating push preferences', async () => {
    const { store, updateAction } = createVuexStore([
      'push_conversation_assignment',
    ]);
    const wrapper = shallowMount(NotificationPreferences, {
      global: {
        plugins: [store],
        mocks: {
          $t: key => key,
        },
        stubs: {
          'fluent-icon': true,
        },
      },
    });

    await wrapper.vm.$nextTick();
    wrapper.vm.selectedPushFlags = ['push_conversation_assignment'];
    wrapper.vm.handlePushInput('push_conversation_mention');

    expect(updateAction).toHaveBeenCalledWith(expect.anything(), {
      selectedEmailFlags: [],
      selectedPushFlags: [
        'push_conversation_assignment',
        'push_conversation_mention',
      ],
    });
  });
});
