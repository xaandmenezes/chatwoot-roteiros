import { mount } from '@vue/test-utils';
import { withFullI18n } from 'test-i18n';
import MessagePreview from '../MessagePreview.vue';

withFullI18n('en');

const mountPreview = message =>
  mount(MessagePreview, {
    props: { message },
    global: {
      stubs: {
        'fluent-icon': {
          props: { icon: String },
          template: '<span data-test="fluent-icon" :data-icon="icon" />',
        },
      },
    },
  });

describe('widgets MessagePreview', () => {
  it('shows image fluent icon and Sticker label for sticker messages', () => {
    const stickerMessage = mountPreview({
      content_type: 'sticker',
      content: null,
      attachments: [{ file_type: 'image', extension: 'webp' }],
    });
    expect(stickerMessage.text()).toContain('Sticker');
    expect(
      stickerMessage
        .findAll('[data-test="fluent-icon"]')
        .some(el => el.attributes('data-icon') === 'image')
    ).toBe(true);

    const webpMessage = mountPreview({
      content_type: 'text',
      content: '',
      attachments: [{ file_type: 'image', meta: { is_sticker: true } }],
    });
    expect(webpMessage.text()).toContain('Sticker');
  });

  it('keeps Picture message for non-sticker images', () => {
    const wrapper = mountPreview({
      content_type: 'text',
      content: '',
      attachments: [{ file_type: 'image', extension: 'jpg' }],
    });
    expect(wrapper.text()).toContain('Picture message');
  });
});
