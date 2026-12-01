import { flushPromises, mount } from '@vue/test-utils';
import StickersAPI from 'dashboard/api/stickers';
import Banner from 'dashboard/components-next/banner/Banner.vue';
import StickerPickerModal from '../StickerPickerModal.vue';

vi.mock('dashboard/api/stickers', () => ({
  default: {
    get: vi.fn(),
    show: vi.fn(),
    deliver: vi.fn(),
  },
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

const DialogStub = {
  name: 'Dialog',
  props: {
    title: { type: String, default: '' },
    disableClose: { type: Boolean, default: false },
  },
  emits: ['close'],
  methods: {
    open() {},
    close() {
      this.$emit('close');
    },
  },
  template: `
    <section>
      <h3>{{ title }}</h3>
      <slot />
      <slot name="footer" />
    </section>
  `,
};

const STICKER = {
  id: 3,
  title: 'Joia',
  category: 'Reacoes',
  animated: false,
  file_version: 'blob-1',
  image_url: '/api/v1/accounts/42/stickers/3/download',
};

const deliveredMessage = {
  id: 99,
  conversation_id: 7,
  content_type: 'sticker',
};

const mountPicker = (props = {}) =>
  mount(StickerPickerModal, {
    props: { conversationId: 7, ...props },
    global: {
      stubs: {
        Dialog: DialogStub,
        Icon: true,
        Spinner: true,
        'fluent-icon': true,
      },
      mocks: { $t: key => key },
    },
  });

const clickSticker = async (wrapper, title = STICKER.title) => {
  await wrapper.get(`button[aria-label="${title}"]`).trigger('click');
};

describe('StickerPickerModal', () => {
  beforeEach(() => {
    StickersAPI.get.mockReset();
    StickersAPI.show.mockReset();
    StickersAPI.deliver.mockReset();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('loads active stickers and searches after debounce', async () => {
    vi.useFakeTimers();
    StickersAPI.get.mockResolvedValue({ data: { payload: [STICKER] } });

    const wrapper = mountPicker();
    await flushPromises();

    expect(StickersAPI.get).toHaveBeenCalledWith({
      status: 'active',
      query: undefined,
    });
    expect(wrapper.text()).toContain('Joia');

    await wrapper.find('input[type="search"]').setValue('joi');
    await vi.advanceTimersByTimeAsync(300);
    await flushPromises();

    expect(StickersAPI.get).toHaveBeenLastCalledWith({
      status: 'active',
      query: 'joi',
    });
  });

  it('shows empty, no-results, and retryable load-error states', async () => {
    StickersAPI.get
      .mockRejectedValueOnce(new Error('network'))
      .mockResolvedValueOnce({ data: { payload: [] } });

    const wrapper = mountPicker();
    await flushPromises();
    expect(wrapper.text()).toContain('STICKER_PICKER.LOAD_ERROR');

    await wrapper.findComponent(Banner).vm.$emit('action');
    await flushPromises();
    expect(wrapper.text()).toContain('STICKER_PICKER.EMPTY');
  });

  it('shows reply quote banner when inReplyTo is provided and sends inReplyToId', async () => {
    StickersAPI.get.mockResolvedValue({ data: { payload: [STICKER] } });
    StickersAPI.deliver.mockResolvedValue({
      data: { payload: { message: deliveredMessage } },
    });

    const wrapper = mountPicker({
      inReplyTo: { id: 55, content: 'Oi!', attachments: [] },
    });
    await flushPromises();

    expect(wrapper.find('[data-test="sticker-reply-banner"]').text()).toContain(
      'Oi!'
    );

    await clickSticker(wrapper);
    await flushPromises();

    expect(StickersAPI.deliver).toHaveBeenCalledWith({
      conversationId: 7,
      stickerId: 3,
      attemptKey: expect.any(String),
      fileVersion: 'blob-1',
      inReplyToId: 55,
    });
    expect(wrapper.emitted('sent')[0]).toEqual([deliveredMessage]);
  });

  it('locks the grid while delivery is in flight', async () => {
    let resolveDelivery;
    StickersAPI.get.mockResolvedValue({ data: { payload: [STICKER] } });
    StickersAPI.deliver.mockReturnValue(
      new Promise(resolve => {
        resolveDelivery = resolve;
      })
    );

    const wrapper = mountPicker();
    await flushPromises();

    await clickSticker(wrapper);
    expect(
      wrapper
        .get(`button[aria-label="${STICKER.title}"]`)
        .attributes('disabled')
    ).toBeDefined();
    expect(wrapper.findComponent(DialogStub).props('disableClose')).toBe(true);

    await clickSticker(wrapper);
    expect(StickersAPI.deliver).toHaveBeenCalledTimes(1);

    resolveDelivery({ data: { payload: { message: deliveredMessage } } });
    await flushPromises();
  });

  it('keeps attemptKey on sticker_changed, refreshes version, and handles archived and reply errors', async () => {
    StickersAPI.get.mockResolvedValue({ data: { payload: [STICKER] } });
    StickersAPI.show.mockResolvedValue({
      data: { payload: { ...STICKER, file_version: 'blob-2' } },
    });
    StickersAPI.deliver
      .mockRejectedValueOnce({
        response: { data: { error: 'sticker_changed' } },
      })
      .mockResolvedValueOnce({
        data: { payload: { message: deliveredMessage } },
      });

    const wrapper = mountPicker();
    await flushPromises();

    await clickSticker(wrapper);
    await flushPromises();

    expect(wrapper.text()).toContain('STICKER_PICKER.SEND_ERROR.CHANGED');
    const firstCall = StickersAPI.deliver.mock.calls[0][0];

    await clickSticker(wrapper);
    await flushPromises();
    const secondCall = StickersAPI.deliver.mock.calls[1][0];
    expect(secondCall.attemptKey).toBe(firstCall.attemptKey);
    expect(secondCall.fileVersion).toBe('blob-2');
  });

  it.each([
    ['sticker_archived', 'STICKER_PICKER.SEND_ERROR.ARCHIVED', true],
    [
      'sticker_attempt_mismatch',
      'STICKER_PICKER.SEND_ERROR.ATTEMPT_MISMATCH',
      false,
    ],
    [
      'sticker_channel_unsupported',
      'STICKER_PICKER.SEND_ERROR.CHANNEL_UNSUPPORTED',
      false,
    ],
    [
      'sticker_invalid_reply_target',
      'STICKER_PICKER.SEND_ERROR.INVALID_REPLY_TARGET',
      false,
    ],
    ['sticker_delivery_failed', 'STICKER_PICKER.SEND_ERROR.FAILED', false],
  ])(
    'displays error banner for %s',
    async (errorCode, expectedText, disablesSticker) => {
      StickersAPI.get.mockResolvedValue({ data: { payload: [STICKER] } });
      StickersAPI.show.mockResolvedValue({
        data: { payload: { ...STICKER, archived: disablesSticker } },
      });
      StickersAPI.deliver.mockRejectedValueOnce({
        response: { data: { error: errorCode } },
      });

      const wrapper = mountPicker();
      await flushPromises();
      await clickSticker(wrapper);
      await flushPromises();

      expect(wrapper.text()).toContain(expectedText);
      const disabled = wrapper
        .get(`button[aria-label="${STICKER.title}"]`)
        .attributes('disabled');
      if (disablesSticker) expect(disabled).toBeDefined();
      else expect(disabled).toBeUndefined();
    }
  );
});
