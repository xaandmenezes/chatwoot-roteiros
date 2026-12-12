import { mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { withFullI18n } from 'test-i18n';
import CommercialKanbanCard from '../CommercialKanbanCard.vue';

withFullI18n('pt_BR');

const createMockStore = () =>
  createStore({
    modules: {
      commercialKanban: {
        namespaced: true,
        getters: {
          getConversations: () => [],
        },
        actions: {
          syncConversationTemperature: vi.fn(),
        },
      },
    },
    actions: {
      updateCustomAttributes: vi.fn(),
    },
  });

const BASE_STAGES = [
  { id: 1, name: 'Novo Lead', position: 0, color: '#3B82F6', active: true },
  { id: 2, name: 'Sondagem', position: 1, color: '#5B5BD6', active: true },
];

const BASE_CONVERSATION = {
  id: 42,
  psr_funnel_stage_id: 1,
  temperatura_lead: 'quente',
  custom_attributes: { temperatura_lead: 'quente' },
  unread_count: 3,
  last_activity_at: '2026-12-11T14:30:00Z',
  contact: {
    id: 10,
    name: 'Maria Oliveira',
    phone_number: '+5573999887766',
    email: 'maria@example.com',
  },
  assignee: {
    id: 5,
    name: 'Carlos Silva',
    available_name: 'Carlos S.',
    thumbnail: 'https://example.com/carlos.png',
  },
  inbox: {
    id: 8,
    name: 'WhatsApp Comercial',
  },
  last_message: {
    id: 500,
    content: 'Quero orçamento para 4 pessoas em janeiro',
    message_type: 'incoming',
    private: false,
    created_at: '2026-12-11T14:30:00Z',
  },
};

const mountCard = (props = {}) =>
  mount(CommercialKanbanCard, {
    props: {
      conversation: BASE_CONVERSATION,
      accountId: 9,
      activeStages: BASE_STAGES,
      ...props,
    },
    global: {
      plugins: [createMockStore()],
      stubs: {
        teleport: true,
        Icon: {
          props: ['icon'],
          template: '<span :data-icon="icon" />',
        },
        RouterLink: {
          props: ['to'],
          template: '<a :href="to"><slot /></a>',
        },
      },
    },
  });

describe('CommercialKanbanCard', () => {
  it('renders contact details, conversation link, temperature badge, assignee avatar, and message preview', () => {
    const wrapper = mountCard();

    expect(wrapper.text()).toContain('Maria Oliveira');
    expect(wrapper.text()).toContain('+5573999887766');
    expect(wrapper.text()).toContain('#42');
    expect(wrapper.find('[data-testid="card-unread-count"]').text()).toBe('3');

    const link = wrapper.find('[data-testid="open-conversation-link"]');
    expect(link.attributes('href')).toBe('/app/accounts/9/conversations/42');

    const tempTrigger = wrapper.find(
      '[data-testid="lead-temperature-trigger"]'
    );
    expect(tempTrigger.exists()).toBe(true);
    expect(tempTrigger.attributes('data-temperature')).toBe('quente');

    expect(wrapper.find('[data-testid="card-assignee"]').text()).toContain(
      'Carlos S.'
    );
    expect(wrapper.find('img').attributes('src')).toBe(
      'https://example.com/carlos.png'
    );

    const preview = wrapper.find('[data-testid="card-message-preview"]');
    expect(preview.text()).toContain(
      'Quero orçamento para 4 pessoas em janeiro'
    );
    expect(preview.text()).toContain('WhatsApp Comercial');
    expect(
      preview.find('[data-icon="i-lucide-arrow-down-left"]').exists()
    ).toBe(true);
  });

  it('renders unassigned state and empty message fallback cleanly', () => {
    const wrapper = mountCard({
      conversation: {
        ...BASE_CONVERSATION,
        assignee: null,
        last_message: null,
        unread_count: 0,
      },
    });

    expect(wrapper.find('[data-testid="card-unread-count"]').exists()).toBe(
      false
    );
    expect(wrapper.find('[data-testid="card-assignee"]').text()).toContain(
      'Sem responsável'
    );
    expect(
      wrapper.find('[data-testid="card-message-preview"]').text()
    ).toContain('Sem mensagens');
  });

  it('renders subtle inactive stage badge when card came from an inactive stage', () => {
    const wrapper = mountCard({
      conversation: {
        ...BASE_CONVERSATION,
        psr_funnel_stage_id: 99,
      },
      inactiveStage: {
        id: 99,
        name: 'Etapa Arquivada',
        active: false,
      },
    });

    const badge = wrapper.find('[data-testid="inactive-stage-badge"]');
    expect(badge.exists()).toBe(true);
    expect(badge.text()).toContain('Etapa inativa: Etapa Arquivada');
  });

  it('emits moveStage when selecting another stage or clearing stage from the dropdown', async () => {
    const wrapper = mountCard();
    const select = wrapper.find('[data-testid="card-stage-select"]');

    await select.setValue('2');
    await select.setValue('');

    expect(wrapper.emitted('moveStage')).toEqual([
      [{ conversationId: 42, stageId: 2 }],
      [{ conversationId: 42, stageId: null }],
    ]);
  });
});
