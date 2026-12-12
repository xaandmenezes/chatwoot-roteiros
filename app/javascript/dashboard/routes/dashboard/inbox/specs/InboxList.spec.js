import { flushPromises, shallowMount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { describe, it, expect, beforeEach, vi } from 'vitest';
import InboxList from '../InboxList.vue';

const mockRouterPush = vi.fn();
const mockRouterReplace = vi.fn();
const mockRoute = {
  name: 'inbox_view',
  params: { id: '5' },
};

vi.mock('vue-router', () => ({
  useRoute: () => mockRoute,
  useRouter: () => ({
    push: mockRouterPush,
    replace: mockRouterReplace,
  }),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: key => key,
  }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
  useTrack: vi.fn(),
}));

vi.mock('dashboard/composables/useUISettings', () => ({
  useUISettings: () => ({
    uiSettings: { value: { inbox_filter_by: {} } },
  }),
}));

const buildStore = ({
  notifications = [],
  onRead = vi.fn().mockResolvedValue(),
  onUnreadCount = vi.fn().mockResolvedValue(),
} = {}) =>
  createStore({
    modules: {
      notifications: {
        namespaced: true,
        getters: {
          getMeta: () => ({ unreadCount: 2, count: notifications.length }),
          getUIFlags: () => ({
            isFetching: false,
            isAllNotificationsLoaded: true,
          }),
          getFilteredNotificationsV4: () => () => notifications,
        },
        actions: {
          clear: vi.fn(),
          index: vi.fn(),
          setNotificationFilters: vi.fn(),
          updateNotificationFilters: vi.fn(),
          read: onRead,
          unReadCount: onUnreadCount,
        },
      },
      inboxes: {
        namespaced: true,
        getters: {
          getInboxById: () => id => ({ id, name: 'WhatsApp' }),
        },
      },
    },
  });

describe('InboxList', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mockRoute.params = { id: '5' };
  });

  it('opens conversation when clicking a Psr::SalesTask notification linked to a conversation', async () => {
    const onRead = vi.fn().mockResolvedValue();
    const onUnreadCount = vi.fn().mockResolvedValue();
    const salesTaskNotification = {
      id: 101,
      notificationType: 'sales_task_due',
      primaryActorId: 5,
      primaryActorType: 'Psr::SalesTask',
      primaryActor: {
        id: 5,
        title: 'Ligar para cliente',
        conversationId: 42,
        inboxId: 9,
      },
    };
    const store = buildStore({
      notifications: [salesTaskNotification],
      onRead,
      onUnreadCount,
    });

    const wrapper = shallowMount(InboxList, {
      global: {
        plugins: [store],
        stubs: {
          'router-view': true,
        },
      },
    });
    await flushPromises();

    const card = wrapper.findComponent({ name: 'InboxCard' });
    // Task id 5 must NOT be highlighted as active when currentConversationId is 5
    expect(card.classes()).not.toContain('active');

    await card.vm.$emit('click');
    await flushPromises();

    expect(onRead).toHaveBeenCalledWith(expect.anything(), {
      id: 101,
      primaryActorId: 5,
      primaryActorType: 'Psr::SalesTask',
      unreadCount: 2,
    });
    expect(onUnreadCount).toHaveBeenCalled();
    expect(mockRouterPush).toHaveBeenCalledWith({
      name: 'inbox_view_conversation',
      params: { inboxId: 9, type: 'conversation', id: 42 },
    });
  });

  it('navigates to sales_tasks_index for contact-only Psr::SalesTask notifications', async () => {
    const onRead = vi.fn().mockResolvedValue();
    const salesTaskNotification = {
      id: 102,
      notificationType: 'sales_task_due',
      primaryActorId: 7,
      primaryActorType: 'Psr::SalesTask',
      primaryActor: {
        id: 7,
        title: 'Follow-up contato',
        conversationId: null,
        inboxId: null,
      },
    };
    const store = buildStore({
      notifications: [salesTaskNotification],
      onRead,
    });

    const wrapper = shallowMount(InboxList, {
      global: {
        plugins: [store],
        stubs: {
          'router-view': true,
        },
      },
    });
    await flushPromises();

    await wrapper.findComponent({ name: 'InboxCard' }).vm.$emit('click');
    await flushPromises();

    expect(onRead).toHaveBeenCalled();
    expect(mockRouterPush).toHaveBeenCalledWith({ name: 'sales_tasks_index' });
  });
});
