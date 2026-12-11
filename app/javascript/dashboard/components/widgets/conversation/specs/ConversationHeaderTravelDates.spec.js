import { mount } from '@vue/test-utils';
import { ref } from 'vue';
import { withFullI18n } from 'test-i18n';
import ConversationHeader from '../ConversationHeader.vue';

withFullI18n('pt_BR');

const mockContactFromStore = ref({});
const mockSelectedChat = ref({});

vi.mock('vuex', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useStore: () => ({
      getters: {
        getSelectedChat: mockSelectedChat.value,
        getCurrentAccountId: 1,
        'contacts/getContact': () => mockContactFromStore.value,
        'inboxes/getInbox': () => ({ id: 1, name: 'WhatsApp' }),
        'inboxes/getInboxes': [{ id: 1 }],
      },
    }),
  };
});

vi.mock('vue-router', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useRoute: () => ({
      params: {},
      name: 'inbox_conversation',
    }),
  };
});

vi.mock('dashboard/composables/useInbox', () => ({
  useInbox: () => ({
    isAWebWidgetInbox: { value: false },
    isAnEmailChannel: { value: false },
  }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const buildChat = (senderCustomAttributes = {}) => ({
  id: 42,
  inbox_id: 1,
  status: 'open',
  labels: [],
  contact_labels: [],
  meta: {
    sender: {
      id: 7,
      name: 'Maria Silva',
      thumbnail: '',
      availability_status: 'online',
      custom_attributes: senderCustomAttributes,
    },
  },
});

describe('ConversationHeader travel dates', () => {
  let wrapper;

  const mountHeader = chat => {
    wrapper = mount(ConversationHeader, {
      props: { chat },
      global: {
        stubs: {
          BackButton: true,
          InboxName: true,
          MoreActions: true,
          Avatar: true,
          SLACardLabel: true,
          ConversationCallButton: true,
          ConversationLabels: true,
          'fluent-icon': true,
        },
      },
    });
    return wrapper;
  };

  beforeEach(() => {
    mockContactFromStore.value = { id: 7, name: 'Maria Silva' };
    mockSelectedChat.value = buildChat();
  });

  afterEach(() => {
    wrapper?.unmount();
    wrapper = null;
  });

  it('displays travel dates next to #id when contact in store has travel dates', () => {
    const year = new Date().getFullYear();
    mockContactFromStore.value = {
      id: 7,
      name: 'Maria Silva',
      custom_attributes: {
        data_de_chegada: `${year}-12-24T03:00:00.000Z`,
        fim_da_viagem: `${year}-12-31T03:00:00.000Z`,
      },
    };
    const chat = buildChat();
    mockSelectedChat.value = chat;

    mountHeader(chat);
    const badge = wrapper.find('[data-testid="contact-travel-dates"]');

    expect(wrapper.text()).toContain('#42');
    expect(badge.exists()).toBe(true);
    expect(badge.text()).toBe('24/12 – 31/12');
  });

  it('falls back to chat.meta.sender.custom_attributes when store contact has none yet', () => {
    const year = new Date().getFullYear();
    const chat = buildChat({
      data_de_chegada: `${year}-11-10T00:00:00.000Z`,
    });
    mockSelectedChat.value = chat;

    mountHeader(chat);
    const badge = wrapper.find('[data-testid="contact-travel-dates"]');

    expect(badge.exists()).toBe(true);
    expect(badge.text()).toBe('Cheg. 10/11');
  });

  it('hides travel dates completely when contact has no travel dates', () => {
    const chat = buildChat();
    mockSelectedChat.value = chat;

    mountHeader(chat);
    expect(wrapper.find('[data-testid="contact-travel-dates"]').exists()).toBe(
      false
    );
    expect(wrapper.find('.conversation--header--actions').text()).toBe('#42');
  });

  it('does not fall back to stale sender attributes when store contact cleared them', () => {
    const year = new Date().getFullYear();
    mockContactFromStore.value = {
      id: 7,
      name: 'Maria Silva',
      custom_attributes: {},
    };
    const chat = buildChat({
      data_de_chegada: `${year}-11-10T00:00:00.000Z`,
    });
    mockSelectedChat.value = chat;

    mountHeader(chat);
    expect(wrapper.find('[data-testid="contact-travel-dates"]').exists()).toBe(
      false
    );
  });
});
