import { shallowMount } from '@vue/test-utils';
import ConversationCard from '../ConversationCard.vue';

const defaultChat = {
  id: 1,
  labels: [],
  messages: [],
  priority: null,
  unread_count: 0,
  timestamp: 1700000000,
  created_at: 1700000000,
};

const mountComponent = (chat, currentContact = {}, props = {}) =>
  shallowMount(ConversationCard, {
    props: {
      chat: { ...defaultChat, ...chat },
      currentContact: {
        name: 'Jane Doe',
        thumbnail: '',
        availability_status: 'offline',
        ...currentContact,
      },
      inbox: { id: 1 },
      ...props,
    },
    global: {
      stubs: {
        'fluent-icon': true,
      },
    },
  });

describe('ConversationCard', () => {
  it('does not reserve the labels row when only a persisted SLA policy id is present', () => {
    const wrapper = mountComponent({ sla_policy_id: 1, applied_sla: null });

    expect(wrapper.findComponent({ name: 'ConversationLabels' }).exists()).toBe(
      false
    );
  });

  it('shows the labels row when an active applied SLA is present', () => {
    const wrapper = mountComponent({
      sla_policy_id: 1,
      applied_sla: { id: 1 },
    });

    expect(wrapper.findComponent({ name: 'ConversationLabels' }).exists()).toBe(
      true
    );
  });

  it('does not reserve the labels row when the contact is blocked', () => {
    const wrapper = mountComponent(
      {
        sla_policy_id: 1,
        applied_sla: { id: 1 },
      },
      { blocked: true }
    );

    expect(wrapper.findComponent({ name: 'ConversationLabels' }).exists()).toBe(
      false
    );
  });

  it('uses the bot icon for a Captain assignee', () => {
    const wrapper = mountComponent(
      { meta: { assignee_type: 'Captain::Assistant' } },
      {},
      { showAssignee: true, assignee: { name: 'Captain' } }
    );

    expect(wrapper.findComponent({ name: 'Icon' }).props('icon')).toBe(
      'i-lucide-bot'
    );
    expect(wrapper.findAllComponents({ name: 'Avatar' })).toHaveLength(1);
  });

  it('renders the assignee avatar for a human agent', () => {
    const wrapper = mountComponent(
      { meta: { assignee_type: 'User' } },
      {},
      {
        showAssignee: true,
        assignee: {
          name: 'Maria Silva',
          thumbnail: 'https://example.com/maria.png',
        },
      }
    );

    const avatars = wrapper.findAllComponents({ name: 'Avatar' });
    expect(avatars).toHaveLength(2);
    expect(avatars[0].classes()).toContain('mt-8');
    expect(avatars[1].props('name')).toBe('Maria Silva');
    expect(avatars[1].props('src')).toBe('https://example.com/maria.png');
    expect(avatars[1].props('size')).toBe(16);
    expect(avatars[1].props('roundedFull')).toBe(true);
    expect(wrapper.findComponent({ name: 'Icon' }).exists()).toBe(false);
  });

  it('does not render an assignee avatar when unassigned', () => {
    const wrapper = mountComponent(
      {},
      {},
      { showAssignee: true, assignee: {} }
    );

    const avatars = wrapper.findAllComponents({ name: 'Avatar' });
    expect(avatars).toHaveLength(1);
    expect(avatars[0].classes()).toContain('mt-4');
  });

  it('renders LeadTemperatureBadge even when labels are empty', () => {
    const wrapper = mountComponent({
      labels: [],
      contact_labels: [],
      custom_attributes: { temperatura_lead: 'quente' },
    });

    const badge = wrapper.findComponent({ name: 'LeadTemperatureBadge' });
    expect(badge.exists()).toBe(true);
    expect(badge.props('value')).toBe('quente');
    expect(wrapper.findComponent({ name: 'ConversationLabels' }).exists()).toBe(
      false
    );
  });

  it('does not render LeadTemperatureBadge when temperatura_lead is unset', () => {
    const wrapper = mountComponent({
      labels: [],
      custom_attributes: {},
    });

    expect(
      wrapper.findComponent({ name: 'LeadTemperatureBadge' }).exists()
    ).toBe(false);
  });

  it('renders funnel stage badge below labels when funnelStage prop is provided', () => {
    const wrapper = mountComponent(
      {
        labels: ['vip'],
        custom_attributes: { temperatura_lead: 'muito quente' },
      },
      {},
      {
        funnelStage: { id: 3, name: 'Negociação', color: '#F59E0B' },
      }
    );

    const stageBadge = wrapper.find(
      '[data-testid="conversation-card-funnel-stage"]'
    );
    expect(stageBadge.exists()).toBe(true);
    expect(stageBadge.text()).toContain('Negociação');
    expect(
      wrapper.findComponent({ name: 'LeadTemperatureBadge' }).props('value')
    ).toBe('muito quente');
  });

  it('renders the shared badge when shared_participant_ids contains a user other than the assignee', () => {
    const wrapper = mountComponent(
      {
        shared_participant_ids: [2],
        meta: { assignee: { id: 1, name: 'Ana' } },
      },
      {},
      { assignee: { id: 1, name: 'Ana' } }
    );

    expect(
      wrapper.find('[data-testid="conversation-card-shared-badge"]').exists()
    ).toBe(true);
  });

  it('does not render the shared badge when shared_participant_ids only contains the assignee', () => {
    const wrapper = mountComponent(
      {
        shared_participant_ids: [1],
        meta: { assignee: { id: 1, name: 'Ana' } },
      },
      {},
      { assignee: { id: 1, name: 'Ana' } }
    );

    expect(
      wrapper.find('[data-testid="conversation-card-shared-badge"]').exists()
    ).toBe(false);
  });
});
