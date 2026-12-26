import { shallowMount } from '@vue/test-utils';
import ConversationCardExpanded from '../ConversationCardExpanded.vue';
import LeadTemperatureBadge from 'dashboard/components-next/Conversation/LeadTemperatureBadge.vue';
import ConversationLabels from 'dashboard/components-next/Conversation/ConversationLabels.vue';

const defaultChat = {
  id: 10,
  labels: [],
  contact_labels: [],
  messages: [],
  status: 'open',
  priority: null,
  unread_count: 0,
  timestamp: 1700000000,
  created_at: 1700000000,
  custom_attributes: {},
};

const mountCard = (chatOverrides = {}) =>
  shallowMount(ConversationCardExpanded, {
    props: {
      chat: { ...defaultChat, ...chatOverrides },
      currentContact: {
        id: 1,
        name: 'Carlos Souza',
        thumbnail: '',
        availability_status: 'offline',
      },
      inbox: { id: 1, name: 'WhatsApp' },
    },
  });

describe('ConversationCardExpanded', () => {
  it('collapses the labels grid column when neither labels nor temperatura_lead are set', () => {
    const wrapper = mountCard();

    expect(wrapper.classes()).toContain(
      'grid-cols-[minmax(0,2fr)_max-content]'
    );
    expect(wrapper.findComponent(LeadTemperatureBadge).exists()).toBe(false);
    expect(wrapper.findComponent(ConversationLabels).exists()).toBe(false);
  });

  it('expands the labels section and renders LeadTemperatureBadge when temperatura_lead is set without labels', () => {
    const wrapper = mountCard({
      labels: [],
      contact_labels: [],
      custom_attributes: { temperatura_lead: 'muito quente' },
    });

    expect(wrapper.classes()).toContain(
      'grid-cols-[minmax(0,2fr)_minmax(0,1fr)]'
    );
    const badge = wrapper.findComponent(LeadTemperatureBadge);
    expect(badge.exists()).toBe(true);
    expect(badge.props('value')).toBe('muito quente');
    expect(wrapper.findComponent(ConversationLabels).exists()).toBe(false);
  });

  it('renders both LeadTemperatureBadge and ConversationLabels when both exist', () => {
    const wrapper = mountCard({
      labels: ['vip'],
      custom_attributes: { temperatura_lead: 'quente' },
    });

    expect(wrapper.findComponent(LeadTemperatureBadge).exists()).toBe(true);
    expect(wrapper.findComponent(ConversationLabels).exists()).toBe(true);
  });

  it('expands the labels section and renders the shared badge when shared with a co-responsible', () => {
    const wrapper = mountCard({
      shared_participant_ids: [9],
      meta: { assignee: { id: 4, name: 'Bruno' } },
    });

    expect(wrapper.classes()).toContain(
      'grid-cols-[minmax(0,2fr)_minmax(0,1fr)]'
    );
    expect(
      wrapper.find('[data-testid="conversation-card-shared-badge"]').exists()
    ).toBe(true);
  });

  it('does not render the shared badge when shared_participant_ids only matches the assignee', () => {
    const wrapper = mountCard({
      shared_participant_ids: [4],
      meta: { assignee: { id: 4, name: 'Bruno' } },
    });

    expect(
      wrapper.find('[data-testid="conversation-card-shared-badge"]').exists()
    ).toBe(false);
  });
});
