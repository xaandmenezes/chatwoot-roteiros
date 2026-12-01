import { mount } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import MessagePreview from '../MessagePreview.vue';

withFullI18n('en');

const mountPreview = message =>
  mount(MessagePreview, {
    props: { message },
    global: {
      stubs: {
        Icon: {
          props: { icon: String },
          template: '<span data-test="icon" :data-icon="icon" />',
        },
      },
    },
  });

describe('ConversationCard MessagePreview', () => {
  it('shows sticker icon and label for sticker content_type and uncaptioned webp attachments', () => {
    const stickerMessage = mountPreview({
      content_type: 'sticker',
      content: null,
      attachments: [{ file_type: 'image', extension: 'webp' }],
    });
    expect(stickerMessage.text()).toContain('Sticker');
    expect(
      stickerMessage
        .findAll('[data-test="icon"]')
        .some(el => el.attributes('data-icon') === 'i-lucide-sticker')
    ).toBe(true);

    const webpMessage = mountPreview({
      content_type: 'text',
      content: '',
      attachments: [{ file_type: 'image', content_type: 'image/webp' }],
    });
    expect(webpMessage.text()).toContain('Sticker');

    const lineSticker = mountPreview({
      content_type: 'sticker',
      content: '![sticker](https://example.test/line.png)',
      attachments: [],
    });
    expect(lineSticker.text()).toContain('Sticker');
  });

  it('keeps regular image preview for non-sticker photos', () => {
    const wrapper = mountPreview({
      content_type: 'text',
      content: '',
      attachments: [{ file_type: 'image', content_type: 'image/png' }],
    });
    expect(wrapper.text()).toContain('Picture message');
  });
});
