import { ref } from 'vue';
import { shallowMount } from '@vue/test-utils';
import { describe, it, expect, vi } from 'vitest';
import MessageMeta from '../MessageMeta.vue';
import { MESSAGE_STATUS, MESSAGE_TYPES } from '../constants';

const mockContext = vi.fn();

vi.mock('../provider.js', () => ({
  useMessageContext: () => mockContext(),
}));

vi.mock('dashboard/composables/useInbox', () => ({
  useInbox: () => ({
    isAFacebookInbox: ref(false),
    isALineChannel: ref(false),
    isAPIInbox: ref(true),
    isASmsInbox: ref(false),
    isATelegramChannel: ref(false),
    isATwilioChannel: ref(false),
    isAWebWidgetInbox: ref(false),
    isAWhatsAppChannel: ref(false),
    isAnEmailChannel: ref(false),
    isAnInstagramChannel: ref(false),
    isATiktokChannel: ref(false),
  }),
}));

vi.mock('shared/composables/useExactTimestamp', () => ({
  useExactTimestamp: () => () => '8 de dez., 10:54',
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

const mountMeta = ({
  additionalAttributes = {},
  contentAttributes = {},
} = {}) => {
  mockContext.mockReturnValue({
    status: ref(MESSAGE_STATUS.SENT),
    isPrivate: ref(false),
    isDeletedByCustomer: ref(false),
    createdAt: ref(1796738040),
    sourceId: ref('wamid-1'),
    messageType: ref(MESSAGE_TYPES.OUTGOING),
    additionalAttributes: ref(additionalAttributes),
    contentAttributes: ref(contentAttributes),
  });

  return shallowMount(MessageMeta);
};

describe('MessageMeta', () => {
  it('shows the scheduled indicator when additionalAttributes.scheduledMessageId is present', () => {
    const wrapper = mountMeta({
      additionalAttributes: { scheduledMessageId: 42 },
    });

    const indicator = wrapper.find('[data-test="scheduled-message-indicator"]');
    expect(indicator.exists()).toBe(true);
    expect(indicator.text()).toContain('CONVERSATION.SCHEDULED');
  });

  it('does not show the scheduled indicator for normal messages', () => {
    const wrapper = mountMeta();

    expect(
      wrapper.find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);
  });

  it('hides the scheduled indicator when the message is deleted', () => {
    const wrapper = mountMeta({
      additionalAttributes: { scheduledMessageId: 42 },
      contentAttributes: { deleted: true },
    });

    expect(
      wrapper.find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);
  });
});
