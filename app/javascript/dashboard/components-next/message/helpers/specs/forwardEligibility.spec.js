import {
  getMessageDeliveryStatus,
  isForwardableMessage,
} from '../forwardEligibility';

const API_INBOX = { channel_type: 'Channel::Api' };
const validMessage = (overrides = {}) => ({
  id: 10,
  messageType: 1,
  status: 'sent',
  contentType: 'text',
  content: 'Olá',
  attachments: [],
  private: false,
  contentAttributes: {},
  additionalAttributes: {},
  ...overrides,
});

describe('isForwardableMessage', () => {
  it('accepts text messages and supported attachments in an API inbox', () => {
    expect(isForwardableMessage(validMessage(), API_INBOX)).toBe(true);
    expect(
      isForwardableMessage(
        validMessage({
          attachments: [
            { fileType: 'image' },
            { file_type: 'audio' },
            { fileType: 'video' },
            { fileType: 'file' },
          ],
        }),
        API_INBOX
      )
    ).toBe(true);
    expect(
      isForwardableMessage(
        validMessage({ content: null, attachments: [{ file_type: 'image' }] }),
        API_INBOX
      )
    ).toBe(true);
  });

  it.each([
    ['non API inbox', validMessage(), { channel_type: 'Channel::WebWidget' }],
    ['invalid id', validMessage({ id: 'pending-1' }), API_INBOX],
    ['activity message', validMessage({ messageType: 2 }), API_INBOX],
    ['private message', validMessage({ private: true }), API_INBOX],
    [
      'deleted message',
      validMessage({ contentAttributes: { deleted: true } }),
      API_INBOX,
    ],
    ['failed message', validMessage({ status: 'failed' }), API_INBOX],
    ['progress message', validMessage({ status: 'progress' }), API_INBOX],
    [
      'pending Ryze delivery',
      validMessage({ ryzeDeliveryPending: true }),
      API_INBOX,
    ],
    [
      'queued Ryze delivery',
      validMessage({
        additionalAttributes: {
          ryze_outbound_delivery: { state: 'queued' },
        },
      }),
      API_INBOX,
    ],
    ['non text content', validMessage({ contentType: 'sticker' }), API_INBOX],
    [
      'unsupported attachment',
      validMessage({ attachments: [{ file_type: 'location' }] }),
      API_INBOX,
    ],
    ['empty text', validMessage({ content: '   ' }), API_INBOX],
  ])('rejects %s', (_, message, inbox) => {
    expect(isForwardableMessage(message, inbox)).toBe(false);
  });

  it('derives progress from Ryze delivery state and pending flag', () => {
    expect(getMessageDeliveryStatus(validMessage())).toBe('sent');
    expect(
      getMessageDeliveryStatus(
        validMessage({ ryzeDeliveryPending: true, status: 'sent' })
      )
    ).toBe('progress');
    expect(
      getMessageDeliveryStatus(
        validMessage({
          additionalAttributes: {
            ryzeOutboundDelivery: { state: 'sending' },
          },
        })
      )
    ).toBe('progress');
  });
});
