import { shallowMount } from '@vue/test-utils';
import InboxCard from '../InboxCard.vue';

const UNREAD_DOT = 'p .bg-n-iris-10';
const SENDER_NAME = 'p .font-medium';

const mountCard = (inboxItem = {}) =>
  shallowMount(InboxCard, {
    props: {
      inboxItem: {
        id: 1,
        readAt: null,
        pushMessageBody: 'Jane Doe: Hello there',
        primaryActor: { meta: { sender: { name: 'Jane Doe' } } },
        ...inboxItem,
      },
      stateInbox: { name: 'Support', channelType: 'Channel::WebWidget' },
    },
  });

const messageText = wrapper => wrapper.get('p').text();

describe('InboxCard', () => {
  it('shows the sender name with emphasis followed by the message', () => {
    const wrapper = mountCard();

    expect(wrapper.get(SENDER_NAME).text()).toBe('Jane Doe:');
    expect(messageText(wrapper)).toBe('Jane Doe: Hello there');
  });

  it('shows the unread dot only for unread notifications', () => {
    expect(mountCard().find(UNREAD_DOT).exists()).toBe(true);
    expect(mountCard({ readAt: 1700000000 }).find(UNREAD_DOT).exists()).toBe(
      false
    );
  });

  it('drops the leading separator when there is no sender name', () => {
    const wrapper = mountCard({ pushMessageBody: ': Hello there' });

    expect(wrapper.find(SENDER_NAME).exists()).toBe(false);
    expect(messageText(wrapper)).toBe('Hello there');
  });

  it('shows the whole body as the message when there is no separator', () => {
    const wrapper = mountCard({ pushMessageBody: 'Hello there' });

    expect(wrapper.find(SENDER_NAME).exists()).toBe(false);
    expect(messageText(wrapper)).toBe('Hello there');
  });

  it('emphasises only the text before the first colon', () => {
    const wrapper = mountCard({ pushMessageBody: 'Jane Doe: Meet at 10:30' });

    expect(wrapper.get(SENDER_NAME).text()).toBe('Jane Doe:');
    expect(messageText(wrapper)).toBe('Jane Doe: Meet at 10:30');
  });

  it('shows markup in the sender name and message as text', () => {
    const name = 'Jane <img src="x">';
    const message = '<form><input name="field"></form><b>Hello</b>';
    const wrapper = mountCard({ pushMessageBody: `${name}: ${message}` });

    expect(wrapper.find('form').exists()).toBe(false);
    expect(wrapper.find('input').exists()).toBe(false);
    expect(wrapper.find('img').exists()).toBe(false);
    expect(wrapper.find('b').exists()).toBe(false);
    expect(wrapper.get(SENDER_NAME).text()).toBe(`${name}:`);
    expect(messageText(wrapper)).toBe(`${name}: ${message}`);
  });

  it('renders Psr::SalesTask notifications safely with alarm clock icon and contact avatar', () => {
    const wrapper = mountCard({
      notificationType: 'sales_task_due',
      primaryActorType: 'Psr::SalesTask',
      pushMessageBody: 'Maria Silva: Ligar para cliente',
      primaryActor: {
        id: 12,
        title: 'Ligar para cliente',
        contactName: 'Maria Silva',
        contactThumbnail: 'https://example.com/maria.png',
        conversationId: 42,
        inboxId: 3,
      },
    });

    const avatar = wrapper.findComponent({ name: 'Avatar' });
    expect(avatar.props('name')).toBe('Maria Silva');
    expect(avatar.props('src')).toBe('https://example.com/maria.png');

    const icons = wrapper
      .findAllComponents({ name: 'Icon' })
      .map(icon => icon.props('icon'));
    expect(icons).toContain('i-lucide-bell-ring');
    expect(icons).toContain('i-lucide-alarm-clock');
  });

  it('falls back to task title for avatarName when contactName is missing on Psr::SalesTask', () => {
    const wrapper = mountCard({
      notificationType: 'sales_task_due',
      primaryActorType: 'Psr::SalesTask',
      pushMessageBody: 'Retornar orçamento',
      primaryActor: {
        id: 13,
        title: 'Retornar orçamento',
      },
    });

    const avatar = wrapper.findComponent({ name: 'Avatar' });
    expect(avatar.props('name')).toBe('Retornar orçamento');
    expect(avatar.props('src')).toBe('');
  });
});
