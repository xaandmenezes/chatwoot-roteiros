import { mount, shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import { withFullI18n } from 'test-i18n';
import LeadTemperatureBadge from '../LeadTemperatureBadge.vue';
import ConversationCard from 'dashboard/components/widgets/conversation/ConversationCard.vue';
import ConversationCardExpanded from '../ConversationCard/ConversationCardExpanded.vue';
import ConversationHeader from 'dashboard/components/widgets/conversation/ConversationHeader.vue';
import { buildAttributesFilterTypes } from 'dashboard/components-next/filter/helper/filterHelper';

withFullI18n('pt_BR');

const mockDispatch = vi.fn().mockResolvedValue({});

vi.mock('vuex', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useStore: () => ({
      getters: {
        getSelectedChat: {
          id: 42,
          inbox_id: 1,
          status: 'open',
          labels: [],
          contact_labels: [],
          custom_attributes: { temperatura_lead: ' MUiTo QuEnTe ' },
          meta: {
            sender: { id: 7, name: 'Maria Silva', custom_attributes: {} },
          },
        },
        getCurrentAccountId: 1,
        'contacts/getContact': () => ({ id: 7, name: 'Maria Silva' }),
        'inboxes/getInbox': () => ({ id: 1, name: 'WhatsApp' }),
        'inboxes/getInboxes': [{ id: 1 }],
        'commercialKanban/getStages': [],
        'commercialKanban/getConversations': [],
      },
      dispatch: mockDispatch,
    }),
  };
});

vi.mock('vue-router', async importOriginal => {
  const actual = await importOriginal();
  return {
    ...actual,
    useRoute: () => ({ params: {}, name: 'inbox_conversation' }),
  };
});

vi.mock('dashboard/composables/useInbox', () => ({
  useInbox: () => ({
    isAWebWidgetInbox: ref(false),
    isAnEmailChannel: ref(false),
  }),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const baseChat = customAttributes => ({
  id: 42,
  inbox_id: 1,
  status: 'open',
  priority: null,
  unread_count: 0,
  timestamp: 1700000000,
  created_at: 1700000000,
  labels: [],
  contact_labels: [],
  messages: [],
  custom_attributes: customAttributes,
  meta: {
    sender: {
      id: 7,
      name: 'Maria Silva',
      thumbnail: '',
      availability_status: 'offline',
      custom_attributes: {},
    },
  },
});

const baseContact = {
  id: 7,
  name: 'Maria Silva',
  thumbnail: '',
  availability_status: 'offline',
};

describe('Lead temperature R1 boundary regression checks', () => {
  it('normalizes mixed-case whitespace values and suppresses nil, empty, and invalid values in cards', () => {
    const mixedCondensed = shallowMount(ConversationCard, {
      props: {
        chat: baseChat({ temperatura_lead: ' MUiTo QuEnTe ' }),
        currentContact: baseContact,
        inbox: { id: 1, name: 'WhatsApp' },
      },
    });
    expect(
      mixedCondensed.findComponent(LeadTemperatureBadge).props('value')
    ).toBe('muito quente');

    const mixedExpanded = shallowMount(ConversationCardExpanded, {
      props: {
        chat: baseChat({ temperatura_lead: ' MUiTo QuEnTe ' }),
        currentContact: baseContact,
        inbox: { id: 1, name: 'WhatsApp' },
      },
    });
    expect(mixedExpanded.classes()).toContain(
      'grid-cols-[minmax(0,2fr)_minmax(0,1fr)]'
    );
    expect(
      mixedExpanded.findComponent(LeadTemperatureBadge).props('value')
    ).toBe('muito quente');

    [null, undefined, '', '   ', 'invalido'].forEach(rawVal => {
      const chat = baseChat(
        rawVal === undefined ? {} : { temperatura_lead: rawVal }
      );
      const condensed = shallowMount(ConversationCard, {
        props: {
          chat,
          currentContact: baseContact,
          inbox: { id: 1, name: 'WhatsApp' },
        },
      });
      expect(condensed.findComponent(LeadTemperatureBadge).exists()).toBe(
        false
      );

      const expanded = shallowMount(ConversationCardExpanded, {
        props: {
          chat,
          currentContact: baseContact,
          inbox: { id: 1, name: 'WhatsApp' },
        },
      });
      expect(expanded.classes()).toContain(
        'grid-cols-[minmax(0,2fr)_max-content]'
      );
      expect(expanded.findComponent(LeadTemperatureBadge).exists()).toBe(false);
    });
  });

  it('renders editable LeadTemperatureBadge in ConversationHeader with normalized value or placeholder for invalid/empty', () => {
    const headerValid = mount(ConversationHeader, {
      props: { chat: baseChat({ temperatura_lead: ' MUiTo QuEnTe ' }) },
      global: {
        stubs: {
          teleport: true,
          Icon: true,
          BackButton: true,
          InboxName: true,
          MoreActions: true,
          Avatar: true,
          SLACardLabel: true,
          ConversationCallButton: true,
          ConversationLabels: true,
          ConversationFunnelStageSelector: true,
          'fluent-icon': true,
        },
      },
    });
    const triggerValid = headerValid.find(
      '[data-testid="lead-temperature-trigger"]'
    );
    expect(triggerValid.attributes('data-temperature')).toBe('muito quente');
    expect(triggerValid.text()).toContain('Muito Quente');
    headerValid.unmount();

    const headerInvalid = mount(ConversationHeader, {
      props: { chat: baseChat({ temperatura_lead: 'invalido' }) },
      global: {
        stubs: {
          teleport: true,
          Icon: true,
          BackButton: true,
          InboxName: true,
          MoreActions: true,
          Avatar: true,
          SLACardLabel: true,
          ConversationCallButton: true,
          ConversationLabels: true,
          ConversationFunnelStageSelector: true,
          'fluent-icon': true,
        },
      },
    });
    const triggerInvalid = headerInvalid.find(
      '[data-testid="lead-temperature-trigger"]'
    );
    expect(triggerInvalid.attributes('data-temperature')).toBe('');
    expect(triggerInvalid.text()).toContain('Temperatura');
    headerInvalid.unmount();
  });

  it('builds a searchSelect conversation filter for temperatura_lead with the 3 canonical values', () => {
    const getOperatorTypes = vi.fn(() => [
      { value: 'equal_to', label: 'Equal to' },
      { value: 'not_equal_to', label: 'Not equal to' },
      { value: 'is_present', label: 'Is present' },
      { value: 'is_not_present', label: 'Is not present' },
    ]);

    const filters = buildAttributesFilterTypes(
      [
        {
          attributeKey: 'temperatura_lead',
          attributeDisplayName: 'Temperatura do Lead',
          attributeDisplayType: 'list',
          attributeValues: ['morno', 'quente', 'muito quente'],
        },
      ],
      getOperatorTypes,
      'conversation'
    );

    expect(filters).toHaveLength(1);
    expect(filters[0]).toMatchObject({
      attributeKey: 'temperatura_lead',
      attributeName: 'Temperatura do Lead',
      inputType: 'searchSelect',
      attributeModel: 'customAttributes',
      options: [
        { id: 'morno', name: 'morno' },
        { id: 'quente', name: 'quente' },
        { id: 'muito quente', name: 'muito quente' },
      ],
    });
  });
});
