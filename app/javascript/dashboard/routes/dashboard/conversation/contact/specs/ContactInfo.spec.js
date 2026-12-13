import { mount } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import ContactInfo from '../ContactInfo.vue';

withFullI18n('pt_BR');

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin: false }),
}));

vi.mock('shared/composables/useExactTimestamp', () => ({
  useExactTimestamp: () => () => '10/12/2026',
}));

const mountContactInfo = (contact, accountOverrides = {}) =>
  mount(ContactInfo, {
    props: {
      contact: {
        id: 7,
        name: 'Maria Silva',
        additional_attributes: {},
        custom_attributes: {},
        ...contact,
      },
    },
    global: {
      mocks: {
        $route: { params: { accountId: '1' } },
        $store: {
          getters: {
            'contacts/getUIFlags': {},
            getSelectedChat: { id: 42 },
            'accounts/isFeatureEnabledonAccount': () => false,
            'accounts/getAccount': () => accountOverrides,
            getCurrentAccount: accountOverrides,
          },
          dispatch: vi.fn(),
        },
      },
      stubs: {
        ContactInfoRow: true,
        ViewAllConversations: true,
        EditContact: true,
        Avatar: true,
        ComposeConversation: true,
        SocialProfileLinks: true,
        ContactMergeModal: true,
        ContactDeleteModal: true,
        VoiceCallButton: true,
        InlineInput: true,
        Flag: true,
      },
    },
  });

describe('ContactInfo travel dates', () => {
  it('renders travel dates at the top of contact profile when filled', () => {
    const wrapper = mountContactInfo({
      custom_attributes: {
        data_de_chegada: '2026-12-24T03:00:00.000Z',
        fim_da_viagem: '2026-12-31T03:00:00.000Z',
      },
    });

    const badge = wrapper.find('[data-testid="contact-travel-dates"]');
    expect(badge.exists()).toBe(true);
    expect(badge.text()).toBe('Viagem: 24/12/2026 – 31/12/2026');
  });

  it('hides travel dates completely when empty', () => {
    const wrapper = mountContactInfo({
      custom_attributes: {},
    });

    expect(wrapper.find('[data-testid="contact-travel-dates"]').exists()).toBe(
      false
    );
  });
});

describe('ContactInfo phone protection', () => {
  it('hides voice call button and shows protected phone label when restricted', () => {
    const wrapper = mountContactInfo(
      { phone_number: null, phone_hidden: true },
      { can_view_contact_phone: false }
    );

    expect(wrapper.findComponent({ name: 'VoiceCallButton' }).exists()).toBe(
      false
    );
    const rows = wrapper.findAllComponents({ name: 'ContactInfoRow' });
    const phoneRow = rows.find(row => row.props('icon') === 'call');
    expect(phoneRow.props('value')).toBe('Telefone protegido');
    expect(phoneRow.props('editable')).toBe(false);
    expect(phoneRow.props('showCopy')).toBe(false);
  });
});
