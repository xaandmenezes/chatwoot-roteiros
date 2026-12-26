import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import WhatsappGroupsShortcut from '../WhatsappGroupsShortcut.vue';

const mountShortcut = ({
  unreadGroupsCount = 0,
  latestGroup = null,
  accountId = 1,
} = {}) => {
  const store = createStore({
    getters: {
      getCurrentAccountId: () => accountId,
      'whatsappGroupsSummary/getUnreadGroupsCount': () => unreadGroupsCount,
      'whatsappGroupsSummary/getLatestGroup': () => latestGroup,
    },
  });
  const dispatch = vi.spyOn(store, 'dispatch').mockResolvedValue();

  const wrapper = mount(WhatsappGroupsShortcut, {
    global: {
      plugins: [store],
      mocks: {
        $t: (key, params) =>
          params ? `${key}:${JSON.stringify(params)}` : key,
      },
      stubs: {
        Icon: { template: '<i />' },
        UnreadBadge: {
          props: ['count'],
          template: '<span data-testid="unread-badge">{{ count }}</span>',
        },
        MessagePreview: {
          props: ['message'],
          template:
            '<span data-testid="message-preview">{{ message.content }}</span>',
        },
      },
    },
  });

  return { wrapper, store, dispatch };
};

describe('WhatsappGroupsShortcut', () => {
  it('fetches summary on mount and renders unread highlight with latest group cover', () => {
    const latestGroup = {
      id: 42,
      name: 'Operação Passeios VIP',
      last_activity_at: Math.floor(Date.now() / 1000),
      unread_count: 2,
      last_message: { content: 'Transfer das 14h adiantou' },
    };
    const { wrapper, dispatch } = mountShortcut({
      unreadGroupsCount: 3,
      latestGroup,
    });

    expect(dispatch).toHaveBeenCalledWith('whatsappGroupsSummary/get');
    expect(wrapper.text()).toContain('Operação Passeios VIP:');
    expect(wrapper.find('[data-testid="message-preview"]').text()).toBe(
      'Transfer das 14h adiantou'
    );
    expect(
      wrapper.find('[data-testid="whatsapp-groups-shortcut-new-pill"]').exists()
    ).toBe(true);
    expect(wrapper.find('[data-testid="unread-badge"]').text()).toBe('3');
    expect(
      wrapper.find('[data-testid="whatsapp-groups-shortcut"]').classes()
    ).toContain('bg-n-teal-2');
  });

  it('keeps the last group visible with neutral styling when all groups are read', () => {
    const latestGroup = {
      id: 42,
      name: 'Operação Passeios VIP',
      last_activity_at: Math.floor(Date.now() / 1000) - 300,
      unread_count: 0,
      last_message: { content: 'Ok, confirmado!' },
    };
    const { wrapper } = mountShortcut({
      unreadGroupsCount: 0,
      latestGroup,
    });

    expect(wrapper.text()).toContain('Operação Passeios VIP:');
    expect(wrapper.find('[data-testid="message-preview"]').text()).toBe(
      'Ok, confirmado!'
    );
    expect(
      wrapper.find('[data-testid="whatsapp-groups-shortcut-new-pill"]').exists()
    ).toBe(false);
    expect(wrapper.find('[data-testid="unread-badge"]').exists()).toBe(false);
    expect(
      wrapper.find('[data-testid="whatsapp-groups-shortcut"]').classes()
    ).toContain('bg-n-surface-1');
  });

  it('emits open when clicked and shows fallback text when no group exists yet', async () => {
    const { wrapper } = mountShortcut({
      unreadGroupsCount: 0,
      latestGroup: null,
    });

    expect(wrapper.text()).toContain(
      'CHAT_LIST.WHATSAPP_GROUPS_SHORTCUT.EMPTY'
    );

    await wrapper
      .find('[data-testid="whatsapp-groups-shortcut"]')
      .trigger('click');

    expect(wrapper.emitted('open')).toHaveLength(1);
  });
});
