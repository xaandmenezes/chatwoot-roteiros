import { defineComponent, ref } from 'vue';
import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import { downloadFile } from '@chatwoot/utils';
import { useAlert } from 'dashboard/composables';
import { withFullI18n } from 'test-i18n';
import StickerBubble from '../Sticker.vue';
import SaveStickerDialog from 'dashboard/components/widgets/conversation/Stickers/SaveStickerDialog.vue';
import { provideMessageContext } from '../../provider.js';
import { MESSAGE_STATUS, ORIENTATION } from '../../constants';

withFullI18n('en');

const mockLoadWithRetry = {
  isLoaded: ref(true),
  hasError: ref(false),
  loadWithRetry: vi.fn(),
};

vi.mock('dashboard/composables/loadWithRetry', () => ({
  useLoadWithRetry: () => mockLoadWithRetry,
}));

vi.mock('@chatwoot/utils', () => ({
  downloadFile: vi.fn(),
}));

vi.mock('dashboard/composables', () => ({
  useAlert: vi.fn(),
}));

const mountStickerBubble = ({
  role = 'agent',
  attachment = {
    id: 1,
    fileType: 'image',
    extension: 'webp',
    dataUrl: 'https://example.test/sticker.webp',
    thumbUrl: 'https://example.test/thumb.webp',
    width: 512,
    height: 512,
  },
  contentAttributes = {},
  status = MESSAGE_STATUS.SENT,
} = {}) => {
  const store = createStore({
    getters: {
      getCurrentRole: () => role,
      getSelectedChatAttachments: () => [],
    },
  });

  const Host = defineComponent({
    components: { StickerBubble },
    setup() {
      provideMessageContext({
        id: ref(101),
        conversationId: ref(71),
        attachments: ref([attachment]),
        contentAttributes: ref(contentAttributes),
        status: ref(status),
        inReplyTo: ref(null),
        shouldGroupWithNext: ref(false),
        isCaptainMessage: ref(false),
        isDeletedByCustomer: ref(false),
        showingOriginal: ref(false),
        variant: ref('agent'),
        orientation: ref(ORIENTATION.RIGHT),
      });
    },
    template: '<StickerBubble />',
  });

  return mount(Host, {
    global: {
      plugins: [store],
      stubs: {
        BaseBubble: {
          props: { transparent: Boolean },
          template:
            '<div data-test="base-bubble" :data-transparent="transparent"><slot /></div>',
        },
        SaveStickerDialog: {
          name: 'SaveStickerDialog',
          props: {
            conversationId: [Number, String],
            messageId: [Number, String],
            imageUrl: String,
          },
          emits: ['close', 'saved'],
          template: '<div data-test="save-sticker-dialog" />',
        },
        Icon: true,
      },
    },
  });
};

describe('Sticker bubble', () => {
  beforeEach(() => {
    mockLoadWithRetry.isLoaded.value = true;
    mockLoadWithRetry.hasError.value = false;
    mockLoadWithRetry.loadWithRetry.mockReset();
    downloadFile.mockReset();
    useAlert.mockReset();
  });

  it('renders transparent bubble with full dataUrl image rather than thumbUrl', () => {
    const wrapper = mountStickerBubble();

    const baseBubble = wrapper.get('[data-test="base-bubble"]');
    expect(baseBubble.attributes('data-transparent')).toBe('true');
    expect(mockLoadWithRetry.loadWithRetry).toHaveBeenCalledWith(
      'https://example.test/sticker.webp'
    );

    const img = wrapper.get('img');
    expect(img.attributes('src')).toBe('https://example.test/sticker.webp');
    expect(img.classes()).toContain('skip-context-menu');
  });

  it('shows unavailable fallback when image loading fails', async () => {
    mockLoadWithRetry.isLoaded.value = false;
    mockLoadWithRetry.loadWithRetry.mockImplementation(() => {
      mockLoadWithRetry.hasError.value = true;
    });
    const wrapper = mountStickerBubble();
    await flushPromises();

    expect(wrapper.text()).toContain('This sticker is no longer available.');
    expect(wrapper.find('img').exists()).toBe(false);
  });

  it('shows unavailable fallback when dataUrl is missing or img emits error', async () => {
    const missingUrlWrapper = mountStickerBubble({
      attachment: { id: 1, fileType: 'image', dataUrl: '' },
    });
    expect(missingUrlWrapper.text()).toContain(
      'This sticker is no longer available.'
    );

    mockLoadWithRetry.isLoaded.value = true;
    mockLoadWithRetry.hasError.value = false;
    const imgErrorWrapper = mountStickerBubble();
    await imgErrorWrapper.get('img').trigger('error');
    expect(imgErrorWrapper.text()).toContain(
      'This sticker is no longer available.'
    );
  });

  it('downloads the sticker file on Download click', async () => {
    downloadFile.mockResolvedValue();
    const wrapper = mountStickerBubble();

    await wrapper.get('button[aria-label="Download"]').trigger('click');
    await flushPromises();

    expect(downloadFile).toHaveBeenCalledWith({
      url: 'https://example.test/sticker.webp',
      type: 'image',
      extension: 'webp',
    });
  });

  it('allows administrators to open SaveStickerDialog and hides it for agents, deleted, failed, or pending messages', async () => {
    const agentWrapper = mountStickerBubble({ role: 'agent' });
    expect(
      agentWrapper.find('button[aria-label="Save to library"]').exists()
    ).toBe(false);

    const deletedWrapper = mountStickerBubble({
      role: 'administrator',
      contentAttributes: { deleted: true },
    });
    expect(
      deletedWrapper.find('button[aria-label="Save to library"]').exists()
    ).toBe(false);

    const failedWrapper = mountStickerBubble({
      role: 'administrator',
      status: MESSAGE_STATUS.FAILED,
    });
    expect(
      failedWrapper.find('button[aria-label="Save to library"]').exists()
    ).toBe(false);

    const pendingWrapper = mountStickerBubble({
      role: 'administrator',
      status: MESSAGE_STATUS.PROGRESS,
    });
    expect(
      pendingWrapper.find('button[aria-label="Save to library"]').exists()
    ).toBe(false);

    const adminWrapper = mountStickerBubble({ role: 'administrator' });
    await adminWrapper
      .get('button[aria-label="Save to library"]')
      .trigger('click');

    const dialog = adminWrapper.findComponent(SaveStickerDialog);
    expect(dialog.exists()).toBe(true);
    expect(dialog.props()).toMatchObject({
      conversationId: 71,
      messageId: 101,
      imageUrl: 'https://example.test/sticker.webp',
    });

    dialog.vm.$emit('close');
    await flushPromises();
    expect(adminWrapper.findComponent(SaveStickerDialog).exists()).toBe(false);
  });
});
