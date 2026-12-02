import { describe, it, expect } from 'vitest';
import { mount } from '@vue/test-utils';
import ConversationMentionCard from '../ConversationMentionCard.vue';

const RouterLinkMock = {
  name: 'RouterLink',
  props: ['to'],
  template: '<a :data-to="JSON.stringify(to)"><slot /></a>',
};

describe('ConversationMentionCard.vue', () => {
  it('renders clickable preview link when mention is authorized', () => {
    const wrapper = mount(ConversationMentionCard, {
      props: {
        accountId: 1,
        mention: {
          display_id: 405,
          conversation_id: 405,
          authorized: true,
          contact_name: 'Maria Silva',
          inbox_name: 'WhatsApp Vendas',
          status: 'open',
        },
      },
      global: {
        components: {
          RouterLink: RouterLinkMock,
        },
        stubs: {
          Icon: true,
        },
      },
    });

    const card = wrapper.find(
      '[data-testid="conversation-mention-authorized"]'
    );
    expect(card.exists()).toBe(true);
    expect(card.text()).toContain('#405');
    expect(card.text()).toContain('Maria Silva');
    expect(card.text()).toContain('WhatsApp Vendas');
  });

  it('renders restricted badge without leaking details when unauthorized', () => {
    const wrapper = mount(ConversationMentionCard, {
      props: {
        accountId: 1,
        mention: {
          display_id: 71,
          conversation_id: 71,
          authorized: false,
          contact_name: 'Secret Contact',
          inbox_name: 'Private Inbox',
        },
      },
      global: {
        components: {
          RouterLink: RouterLinkMock,
        },
        stubs: {
          Icon: true,
        },
      },
    });

    const restricted = wrapper.find(
      '[data-testid="conversation-mention-restricted"]'
    );
    expect(restricted.exists()).toBe(true);
    expect(restricted.text()).toContain('#71');
    expect(restricted.text()).toContain('INTERNAL_CHAT.MENTIONS.RESTRICTED');
    expect(restricted.text()).not.toContain('Secret Contact');
    expect(restricted.text()).not.toContain('Private Inbox');
  });
});
