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
  status = MESSAGE_STATUS.SENT,
  isPrivate = false,
  additionalAttributes = {},
  contentAttributes = {},
} = {}) => {
  mockContext.mockReturnValue({
    status: ref(status),
    isPrivate: ref(isPrivate),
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
  it('shows the scheduled badge with teal styling when additionalAttributes.scheduledMessageId is present', () => {
    const wrapper = mountMeta({
      additionalAttributes: { scheduledMessageId: 42 },
    });

    const indicator = wrapper.find('[data-test="scheduled-message-indicator"]');
    expect(indicator.exists()).toBe(true);
    expect(indicator.text()).toContain('CONVERSATION.SCHEDULED');
    expect(indicator.classes()).toContain('bg-n-teal-5');
    expect(indicator.classes()).toContain('text-n-teal-12');
  });

  it('uses error badge colors when a scheduled message fails to deliver', () => {
    const wrapper = mountMeta({
      status: MESSAGE_STATUS.FAILED,
      additionalAttributes: { scheduledMessageId: 42 },
    });

    const indicator = wrapper.find('[data-test="scheduled-message-indicator"]');
    expect(indicator.exists()).toBe(true);
    expect(indicator.classes()).toContain('bg-n-ruby-5');
    expect(indicator.classes()).toContain('text-n-ruby-12');
  });

  it('does not show the scheduled indicator for normal messages', () => {
    const wrapper = mountMeta();

    expect(
      wrapper.find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);
  });

  it('hides the scheduled indicator when the message is deleted or private', () => {
    const deletedWrapper = mountMeta({
      additionalAttributes: { scheduledMessageId: 42 },
      contentAttributes: { deleted: true },
    });
    expect(
      deletedWrapper.find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);

    const privateWrapper = mountMeta({
      isPrivate: true,
      additionalAttributes: { scheduledMessageId: 42 },
    });
    expect(
      privateWrapper.find('[data-test="scheduled-message-indicator"]').exists()
    ).toBe(false);
  });
});
